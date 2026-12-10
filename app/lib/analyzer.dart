import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Rect;
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';
import 'cache.dart';
import 'face_align.dart';
import 'face_model.dart';
import 'people.dart';
import 'score.dart';

class Shot {
  final AssetEntity a; final int year; final DateTime date;
  int sharp = 0, expo = 0, faces = 0; int hash = 0; double? smile, eyes; double tech = 0, faceArea = 0; List<double>? fb; // smile/eyes null = not measured; fb = largest face [l,t,r,b] 0..1
  bool dup = false; Uint8List? faceCrop; Uint8List? thumb;
  List<FaceRec>? faceRecs; // eligible faces, largest first, with embeddings. null = not measured (no model, or detection failed); empty = measured, none eligible
  Shot(this.a, this.date) : year = date.year;
  bool get big => a.width * a.height > 3000000;
  void score() => tech = techScore(sharp: sharp, expo: expo, faces: faces, smile: smile, eyes: eyes, big: big);
  ShotRec toRec() => ShotRec(m: a.modifiedDateSecond ?? 0, sharp: sharp, expo: expo, faces: faces, hash: hash, smile: smile, eyes: eyes, faceArea: faceArea, fb: fb);
  void apply(ShotRec r) { sharp = r.sharp; expo = r.expo; faces = r.faces; hash = r.hash; smile = r.smile; eyes = r.eyes; faceArea = r.faceArea; fb = r.fb == null ? null : [...r.fb!]; score(); }
}

/// Sharpness (Laplacian variance) and exposure on a 160px gray copy, dHash 9x8, and the decoded size. Pure: runs inside Isolate.run.
({int sharp, int expo, int hash, int w, int h})? pixelStats(Uint8List jpeg) {
  img.Image? im; try { im = img.decodeJpg(jpeg) ?? img.decodeImage(jpeg); } catch (_) { im = null; } if (im == null) return null;
  final sm = img.copyResize(im, width: im.width >= im.height ? 160 : (160 * im.width / im.height).round());
  final w = sm.width, h = sm.height; final g = List<double>.filled(w * h, 0);
  double sum = 0; int hi = 0, lo = 0;
  for (int y = 0; y < h; y++) { for (int x = 0; x < w; x++) { final v = sm.getPixel(x, y).luminance.toDouble(); g[y * w + x] = v; sum += v; if (v > 245) hi++; if (v < 10) lo++; } }
  final mean = sum / g.length; double lv = 0; int cnt = 0;
  for (int y = 1; y < h - 1; y++) { for (int x = 1; x < w - 1; x++) { final i = y * w + x; final l = 4 * g[i] - g[i - 1] - g[i + 1] - g[i - w] - g[i + w]; lv += l * l; cnt++; } }
  final sharp = (math.log(1 + lv / math.max(1, cnt)) / math.ln10 * 28).round().clamp(0, 100);
  final clip = (hi + lo) / g.length; final expo = (100 - (mean - 120).abs() * 0.9 - clip * 150).round().clamp(0, 100);
  final hs = img.copyResize(im, width: 9, height: 8, interpolation: img.Interpolation.average); int bits = 0;
  for (int y = 0; y < 8; y++) { for (int x = 0; x < 8; x++) { bits = (bits << 1) | (hs.getPixel(x, y).luminance > hs.getPixel(x + 1, y).luminance ? 1 : 0); } }
  return (sharp: sharp, expo: expo, hash: bits, w: im.width, h: im.height);
}

/// Face crop for the face screen: box [fb] (normalised l,t,r,b) padded by 35% of its larger side, 192px wide JPEG. Null when the bytes do not decode or the box is too small. Pure: runs inside Isolate.run.
Uint8List? cropFaceBytes(Uint8List jpeg, List<double> fb) {
  img.Image? im; try { im = img.decodeJpg(jpeg) ?? img.decodeImage(jpeg); } catch (_) { im = null; } if (im == null || fb.length < 4) return null;
  final rl = fb[0] * im.width, rt = fb[1] * im.height, rr0 = fb[2] * im.width, rb = fb[3] * im.height;
  final pad = (math.max(rr0 - rl, rb - rt) * 0.35).round();
  final l = math.max(0, rl.round() - pad), t = math.max(0, rt.round() - pad);
  final rr = math.min(im.width, rr0.round() + pad), bb = math.min(im.height, rb.round() + pad);
  if (rr - l <= 8 || bb - t <= 8) return null;
  final c = img.copyCrop(im, x: l, y: t, width: rr - l, height: bb - t);
  return Uint8List.fromList(img.encodeJpg(img.copyResize(c, width: 192), quality: 80));
}

/// A detected face in pixels of the analysed thumbnail. Landmarks are named by side in the image (eyeL = the eye with the smaller x), not by ML Kit's names.
typedef RawFace = ({double l, double t, double r, double b, double? yaw, Pt? eyeL, Pt? eyeR, Pt? nose, Pt? mouthL, Pt? mouthR, double? smile, double? eyes});

/// Eligibility for recognition (opening values): box width in thumbnail pixels, |head yaw| in degrees.
const double kFaceMinWidth = 56, kFaceMaxYaw = 35;

/// Faces usable for recognition: wide enough, not turned too far (null yaw passes), both eyes found. Largest first, at most [max].
List<RawFace> eligibleFaces(List<RawFace> faces, {int max = 6}) =>
    ([for (final f in faces) if (f.r - f.l >= kFaceMinWidth && (f.yaw == null || f.yaw!.abs() <= kFaceMaxYaw) && f.eyeL != null && f.eyeR != null) f]..sort((a, b) => (b.r - b.l).compareTo(a.r - a.l))).take(max).toList();

/// The five template slots of face_align (image-left eye, image-right eye, nose, image-left mouth corner, image-right mouth corner) from two eyes and two mouth corners in any order.
/// Sides are decided by x only (ML Kit names are the subject's and differ between cameras). Non-finite points are dropped. A lone mouth corner is placed by x against the eyes' middle, or dropped with fewer than two eyes.
List<Pt?> faceSlots({Pt? eyeA, Pt? eyeB, Pt? nose, Pt? mouthA, Pt? mouthB}) {
  Pt? ok(Pt? p) => p != null && p.x.isFinite && p.y.isFinite ? p : null;
  final ea = ok(eyeA), eb = ok(eyeB), n = ok(nose), ma = ok(mouthA), mb = ok(mouthB);
  if (ea == null || eb == null) return [ea ?? eb, null, n, null, null];
  final eyes = ea.x <= eb.x ? [ea, eb] : [eb, ea];
  Pt? ml, mr;
  if (ma != null && mb != null) { ml = ma.x <= mb.x ? ma : mb; mr = ma.x <= mb.x ? mb : ma; }
  else { final m = ma ?? mb; if (m != null) { if (m.x < (ea.x + eb.x) / 2) { ml = m; } else { mr = m; } } }
  return [eyes[0], eyes[1], n, ml, mr];
}

/// Aligned 112x112 RGB crops, one per landmark set (face_align slot order); null for a set that fails, without affecting the others. Decodes [jpeg] once. Pure: runs inside Isolate.run.
List<Uint8List?> alignFaces(Uint8List jpeg, List<List<Pt?>> marks) {
  img.Image? im; try { im = img.decodeJpg(jpeg) ?? img.decodeImage(jpeg); } catch (_) { im = null; }
  return [for (final m in marks) _alignOne(im, m)];
}

Uint8List? _alignOne(img.Image? im, List<Pt?> m) {
  if (im == null || m.any((p) => p != null && !(p.x.isFinite && p.y.isFinite))) return null;
  try { return alignFace(im, m); } catch (_) { return null; }
}

/// Face records of the eligible faces [el] whose aligned crops (indexes [idx] into [el]) were embedded as [vs] (parallel to [idx]). A face whose embedding failed is skipped.
/// Null (not measured) when there were crops and every embedding failed: a run that fails means "not measured", never "no faces". Box normalised by [w] x [h]; q = box width * [sharp]. Pure.
List<FaceRec>? faceRecsOf(List<RawFace> el, List<int> idx, List<Float32List?> vs, int w, int h, int sharp) {
  if (idx.isNotEmpty && vs.every((v) => v == null)) return null;
  final out = <FaceRec>[];
  for (int k = 0; k < idx.length && k < vs.length; k++) {
    final v = vs[k], f = el[idx[k]]; if (v == null) continue;
    out.add(FaceRec(b: [(f.l / w).clamp(0.0, 1.0), (f.t / h).clamp(0.0, 1.0), (f.r / w).clamp(0.0, 1.0), (f.b / h).clamp(0.0, 1.0)], e: quantize(v), smile: f.smile, eyes: f.eyes, q: (f.r - f.l) * sharp));
  }
  return out;
}

double? _eyesOf(double? l, double? r) => (l != null && r != null) ? math.min(l, r) : (l ?? r);

class Analyzer {
  /// The face embedding model, set once by the app. Null or not ok: no embeddings (faceRecs stays null).
  static FaceModel? model;
  static final FaceDetector _det = FaceDetector(options: FaceDetectorOptions(enableClassification: true, enableLandmarks: true, performanceMode: FaceDetectorMode.fast, minFaceSize: 0.08));
  static Directory? _tmp;

  /// Metadata only: all gallery photos newest first (screenshots and tiny images skipped).
  static int skipSmall = 0, skipShot = 0, total = 0;
  static Future<List<Shot>> list() async {
    skipSmall = 0; skipShot = 0; total = 0;
    final paths = await PhotoManager.getAssetPathList(type: RequestType.image, onlyAll: true);
    if (paths.isEmpty) return [];
    final all = paths.first; final n = await all.assetCountAsync; final out = <Shot>[]; total = n;
    for (int s = 0; s < n; s += 500) {
      final page = await all.getAssetListRange(start: s, end: math.min(n, s + 500));
      for (final a in page) {
        if (a.width * a.height < 80000) { skipSmall++; continue; }
        final rp = a.relativePath ?? ''; if (rp.toLowerCase().contains('screenshot')) { skipShot++; continue; }
        // createDateTime is when the file entered the gallery; old photos copied or restored later look new. The file's modified time keeps the original date, so take the older one.
        DateTime d = a.createDateTime; try { final m = a.modifiedDateTime; if (m.year > 1990 && m.isBefore(d)) d = m; } catch (_) {}
        out.add(Shot(a, d));
      }
    }
    out.sort((x, y) => y.date.compareTo(x.date));
    return out;
  }

  static Future<Uint8List?> thumb(AssetEntity a, int px, {int q = 80}) => a.thumbnailDataWithSize(ThumbnailSize(px, px), quality: q);

  static Uint8List jpeg(img.Image im, {int maxB64 = 86000}) {
    var cur = im; int q = 78;
    while (true) {
      final b = Uint8List.fromList(img.encodeJpg(cur, quality: q));
      if (b.length * 4 ~/ 3 + 8 < maxB64) return b;
      if (q > 45) { q -= 12; } else { cur = img.copyResize(cur, width: (cur.width * 0.8).round()); }
    }
  }

  // Top-level helpers so the isolate closure captures only the bytes.
  static Future<({int sharp, int expo, int hash, int w, int h})?> _stats(Uint8List d) => Isolate.run(() => pixelStats(d));
  static Future<Uint8List?> _crop(Uint8List d, List<double> fb) => Isolate.run(() => cropFaceBytes(d, fb));
  static Future<List<Uint8List?>> _align(Uint8List d, List<List<Pt?>> m) => Isolate.run(() => alignFaces(d, m));

  static RawFace _raw(Face e) {
    Pt? pt(FaceLandmarkType t) { final p = e.landmarks[t]?.position; return p == null ? null : (x: p.x.toDouble(), y: p.y.toDouble()); }
    // no nose: ML Kit's noseBase is the base of the nose, not the template's nose tip, and alignment fits eyes and mouth corners only (face_align.dart)
    final s = faceSlots(eyeA: pt(FaceLandmarkType.leftEye), eyeB: pt(FaceLandmarkType.rightEye), mouthA: pt(FaceLandmarkType.leftMouth), mouthB: pt(FaceLandmarkType.rightMouth));
    final bb = e.boundingBox;
    return (l: bb.left, t: bb.top, r: bb.right, b: bb.bottom, yaw: e.headEulerAngleY, eyeL: s[0], eyeR: s[1], nose: s[2], mouthL: s[3], mouthR: s[4], smile: e.smilingProbability, eyes: _eyesOf(e.leftEyeOpenProbability, e.rightEyeOpenProbability));
  }

  /// Eligible faces aligned (one isolate run) and embedded (two per model run). A face whose alignment or embedding fails is skipped; null when the model stops working meanwhile. Box normalised by the thumbnail size [w] x [h]; q = box width in thumbnail pixels * sharpness.
  static Future<List<FaceRec>?> _recs(FaceModel m, Uint8List data, List<RawFace> raws, int w, int h, int sharp) async {
    final el = eligibleFaces(raws); if (el.isEmpty) return [];
    final crops = await _align(data, [for (final f in el) [f.eyeL, f.eyeR, f.nose, f.mouthL, f.mouthR]]);
    final idx = [for (int i = 0; i < el.length; i++) if (crops[i] != null) i];
    final vs = await m.embedAll([for (final i in idx) crops[i]!]);
    if (!m.ok) return null; // the model stopped working (hung or closed): not measured, rather than "no faces"
    return faceRecsOf(el, idx, vs, w, h, sharp);
  }

  /// Gallery thumbnail and ML Kit on this isolate (plugins); pixel maths through Isolate.run. Smile and eyes come from the prominent faces only.
  /// With a working [model], also the eligible faces with their embeddings ([Shot.faceRecs]); a failure there leaves the other measurements as they are.
  static Future<bool> analyze(Shot s) async {
    final data = await thumb(s.a, 640); if (data == null) return false;
    final p = await _stats(data); if (p == null) return false;
    s.sharp = p.sharp; s.expo = p.expo; s.hash = p.hash; s.faces = 0; s.smile = null; s.eyes = null; s.faceArea = 0; s.fb = null; s.faceRecs = null;
    try {
      _tmp ??= await getTemporaryDirectory(); final f = File('${_tmp!.path}/a.jpg'); await f.writeAsBytes(data, flush: true);
      final faces = await _det.processImage(InputImage.fromFilePath(f.path)); s.faces = faces.length;
      if (faces.isNotEmpty) {
        final pr = prominent([for (final e in faces) (area: e.boundingBox.width * e.boundingBox.height, smile: e.smilingProbability, eyes: _eyesOf(e.leftEyeOpenProbability, e.rightEyeOpenProbability))]);
        s.smile = pr.smile; s.eyes = pr.eyes;
        final r = faces.reduce((a, b) => a.boundingBox.width * a.boundingBox.height >= b.boundingBox.width * b.boundingBox.height ? a : b).boundingBox;
        s.faceArea = r.width * r.height / (p.w * p.h);
        s.fb = [(r.left / p.w).clamp(0.0, 1.0), (r.top / p.h).clamp(0.0, 1.0), (r.right / p.w).clamp(0.0, 1.0), (r.bottom / p.h).clamp(0.0, 1.0)];
      }
      final m = model;
      if (m != null && m.ok) { try { s.faceRecs = await _recs(m, data, [for (final e in faces) _raw(e)], p.w, p.h, s.sharp); } catch (_) {} }
    } catch (_) {}
    s.score();
    return true;
  }

  /// Face crop for the face screen only: the 640px thumbnail (same as analysis), cropped off the UI isolate.
  static Future<Uint8List?> cropFace(AssetEntity a, List<double> fb) async {
    final data = await thumb(a, 640); if (data == null) return null;
    return _crop(data, fb);
  }

  static int _pop(int x) { int c = 0; while (x != 0) { c += x & 1; x = x >>> 1; } return c; }
  static int hd(int a, int b) => _pop(a ^ b);
  static void markDuplicates(List<Shot> ps) {
    final s = [...ps]..sort((a, b) => b.tech.compareTo(a.tech)); final kept = <Shot>[];
    for (final p in s) {
      if (kept.any((k) => _pop(k.hash ^ p.hash) <= 5 && k.date.difference(p.date).inHours.abs() < 3)) { p.dup = true; } else { kept.add(p); }
    }
  }

  /// Union of all faces in an image (PNG bytes, [w] x [h] pixels) as a normalised rect, or null.
  static Future<Rect?> faceUnion(Uint8List png, int w, int h) async {
    _tmp ??= await getTemporaryDirectory(); final f = File('${_tmp!.path}/f.png'); await f.writeAsBytes(png, flush: true);
    final faces = await _det.processImage(InputImage.fromFilePath(f.path)); if (faces.isEmpty) return null;
    double l = 1e9, t = 1e9, r = -1, b = -1;
    for (final fc in faces) { final bb = fc.boundingBox; l = math.min(l, bb.left); t = math.min(t, bb.top); r = math.max(r, bb.right); b = math.max(b, bb.bottom); }
    // heads are taller than the detector box: add room above
    final hh = b - t; t -= hh * 0.25;
    return Rect.fromLTRB((l / w).clamp(0.0, 1.0), (t / h).clamp(0.0, 1.0), (r / w).clamp(0.0, 1.0), (b / h).clamp(0.0, 1.0));
  }
}
