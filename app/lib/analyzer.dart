import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Rect;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show PlatformException;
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
  int dw = 0, dh = 0, detFails = 0; String? detErr; // face detection: size of the image it ran on (0 = unknown); detErr = short error text when it failed (then faces 0 = not measured); detFails see detRetry (cache.dart)
  bool dup = false; Uint8List? faceCrop; Uint8List? thumb;
  List<FaceRec>? faceRecs; // eligible faces, largest first, with embeddings. null = not measured (no model, or detection failed); empty = measured, none eligible
  Shot(this.a, this.date) : year = date.year;
  bool get big => a.width * a.height > 3000000;
  void score() => tech = techScore(sharp: sharp, expo: expo, faces: faces, smile: smile, eyes: eyes, big: big);
  /// Faces were measured: detection ran (false when it failed, see [detErr]).
  /// Faces were measured: detection ran on an image of known size (false when it failed, see [detErr], or when the photo has no such record).
  bool get facesMeasured => detErr == null && dw > 0;
  ShotRec toRec() => ShotRec(m: a.modifiedDateSecond ?? 0, sharp: sharp, expo: expo, faces: faces, hash: hash, smile: smile, eyes: eyes, faceArea: faceArea, fb: fb, dw: dw, dh: dh, de: detErr, dn: detFails);
  void apply(ShotRec r) { sharp = r.sharp; expo = r.expo; faces = r.faces; hash = r.hash; smile = r.smile; eyes = r.eyes; faceArea = r.faceArea; fb = r.fb == null ? null : [...r.fb!]; dw = r.dw; dh = r.dh; detErr = r.de; detFails = r.dn; score(); }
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

/// Face detection runs on a gallery thumbnail whose short side is this many pixels (photo_manager on Android asks Glide for [px] x [px] without a
/// transform; that the short side then comes out at [px] is understood Glide behaviour (default downsample strategy), not read from Glide's source and not
/// checked on a device: the real size is always read from the JPEG, see [jpegSize]). Capped by the original's short side and so that the long side stays
/// within [kDetectMaxLong], see [capPx]. On a 4:3 photo that is 2731x2048: a face 3% of
/// the picture's width is about 82 px wide in landscape and 61 px in portrait (ML Kit's guidance is about 100x100 px for reliable detection; it adds
/// that the minimum face size is not a hard limit). The pixel statistics stay on the 640px thumbnail.
const int kDetectPx = 2048;
/// ML Kit minFaceSize: smallest head width searched, as a fraction of the image width (ML Kit's default is 0.1; 0.11.1 used 0.08, which skipped every face
/// of a group photo where each face is about 3% of the width).
const double kDetectMinFace = 0.02;
/// JPEG quality of the detection image: high, so small faces keep their detail.
const int kDetectQ = 90;

/// Longest side wanted for a requested thumbnail: a 9000x2500 panorama at a 2048 short side would be a 7373x2048 bitmap (about 60 MB), decoded several times.
const int kDetectMaxLong = 3072;

/// The short side to request for a thumbnail of a [w] x [h] original: [want], but not more than the original's short side (a small original is never
/// upscaled) and not so much that the long side passes [kDetectMaxLong] (panoramas). Unknown sizes (0) leave [want]. At least 64.
int capPx(int want, int w, int h) {
  if (w <= 0 || h <= 0) return math.max(64, want);
  final sh = math.min(w, h), lg = math.max(w, h);
  return math.max(64, math.min(math.min(want, sh), (kDetectMaxLong * sh / lg).floor()));
}

/// Width and height from a JPEG's frame header (SOF0..SOF15 except DHT/JPG/DAC), without decoding the pixels; null when [b] is not a JPEG or has no frame header. Pure.
({int w, int h})? jpegSize(Uint8List b) {
  if (b.length < 4 || b[0] != 0xFF || b[1] != 0xD8) return null;
  var i = 2;
  while (i + 3 < b.length) {
    if (b[i] != 0xFF) { i++; continue; }
    final m = b[i + 1];
    if (m == 0xFF) { i++; continue; }
    if (m == 0xD8 || m == 0x01 || (m >= 0xD0 && m <= 0xD7)) { i += 2; continue; } // markers without a length
    if (m == 0xD9 || m == 0xDA) return null; // end of image, or start of scan before any frame header
    final len = (b[i + 2] << 8) | b[i + 3];
    if (m >= 0xC0 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC) {
      if (i + 8 >= b.length) return null;
      final h = (b[i + 5] << 8) | b[i + 6], w = (b[i + 7] << 8) | b[i + 8];
      return w > 0 && h > 0 ? (w: w, h: h) : null;
    }
    i += 2 + len;
  }
  return null;
}

/// A box in pixels of a [w] x [h] image as [l,t,r,b] normalised 0..1 (clamped). Normalised boxes are the same on every thumbnail of the photo
/// (they all keep its aspect ratio), so a box measured on the detection image crops the 640px thumbnail ([cropFaceBytes]) at the same place.
List<double> normBox(double l, double t, double r, double b, int w, int h) => [(l / w).clamp(0.0, 1.0), (t / h).clamp(0.0, 1.0), (r / w).clamp(0.0, 1.0), (b / h).clamp(0.0, 1.0)];

/// What a Shot keeps from detection on a [w] x [h] image: the face count, smile and eyes of the prominent faces ([prominent]), the largest face's
/// area as a share of the image and its normalised box. No face: 0, null, null, 0, null. Pure.
({int faces, double? smile, double? eyes, double faceArea, List<double>? fb}) faceSummary(List<RawFace> fs, int w, int h) {
  if (fs.isEmpty) return (faces: 0, smile: null, eyes: null, faceArea: 0, fb: null);
  final pr = prominent([for (final f in fs) (area: (f.r - f.l) * (f.b - f.t), smile: f.smile, eyes: f.eyes)]);
  final big = fs.reduce((a, b) => (a.r - a.l) * (a.b - a.t) >= (b.r - b.l) * (b.b - b.t) ? a : b);
  return (faces: fs.length, smile: pr.smile, eyes: pr.eyes, faceArea: (big.r - big.l) * (big.b - big.t) / (w * h), fb: normBox(big.l, big.t, big.r, big.b, w, h));
}

/// Quick pass (0.11.4): before the large image, fast-mode detection runs on the 640px thumbnail that the pixel statistics already loaded. Its result is
/// kept only when it found a face and every face it found is at least this many pixels wide there (about 12-16% of the picture's width: close-ups);
/// then the large image is never requested. Fast mode searches heads from 8% of the width, so a face it found below this size, or no face at all,
/// sends the photo to the large image as before (group photos and photos without people cost one quick pass more). Faces smaller than 8% of the width next to a
/// close face are not looked for in such a photo. An opening value, not measured on a device.
const double kQuickMinPx = 100;
/// True when the quick pass's faces [fs] (pixels of the 640px thumbnail) are the photo's result. Pure.
bool quickOk(List<RawFace> fs) => fs.isNotEmpty && fs.every((f) => f.r - f.l >= kQuickMinPx);

/// Where a scan's analysis time went, in milliseconds summed over [n] analysed photos: [base] the 640px thumbnail and the pixel statistics, [quick] the quick pass,
/// [bigImg] fetching the large image, [bigDet] detection on it, [people] aligning and embedding; [quickN] photos settled by the quick pass.
typedef ScanTiming = ({int n, int quickN, int base, int quick, int bigImg, int bigDet, int people});

/// Characters kept of a detection error's text.
const int kErrChars = 220;

/// Short technical text of a detection error for the reason screen, on one line, at most [kErrChars] characters: for a PlatformException (what ML Kit's
/// native side throws through the plugin) its code and message without the class name; otherwise the text, with the type in front unless it already starts with it.
String errText(Object e) {
  String one(String x) => x.replaceAll(RegExp(r'\s+'), ' ').trim();
  final t = e is PlatformException ? '${e.code}: ${one(e.message ?? '')}' : (() { final x = one('$e'), ty = '${e.runtimeType}'; return x.startsWith(ty) ? x : '$ty: $x'; })();
  return t.length > kErrChars ? t.substring(0, kErrChars) : t;
}

/// Detections that timed out in a row on one detector slot after which the rest of the scan skips detection ([detSkip], [Analyzer.skipping]): ML Kit's task keeps running after a Dart timeout,
/// so every later call queues behind it (30 s each) and holds its own decoded bitmap.
const int kDetTimeoutTrip = 2;
/// Timeouts in a row after one detection: a timeout adds one, anything else (a result or another error) ends the row.
int detTimeoutStreak(int streak, {required bool timedOut}) => timedOut ? streak + 1 : 0;
/// True when detection is skipped for the rest of this scan.
bool detSkip(int streak) => streak >= kDetTimeoutTrip;
/// The error text kept for a photo whose detection was skipped: the first timeout's text, bounded like [errText].
String skipText(String first) { final t = 'skipped after timeouts: $first'; return t.length > kErrChars ? t.substring(0, kErrChars) : t; }

/// Thumbnail size for a face crop of box [fb] (normalised) for the 192px people circle: large enough that the face is about 80 px wide, from 640 up to 1536
/// (a cover from a group photo would otherwise ask for a 2048px image and decode it in Dart for a 192px crop).
int cropPx(List<double> fb) { final fw = fb.length < 4 ? 0.0 : fb[2] - fb[0]; return fw <= 0 || !fw.isFinite ? 640 : (80 / fw).ceil().clamp(640, 1536); }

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

/// A detected face in pixels of the detection image ([kDetectPx]). Landmarks are named by side in the image (eyeL = the eye with the smaller x), not by ML Kit's names.
typedef RawFace = ({double l, double t, double r, double b, double? yaw, Pt? eyeL, Pt? eyeR, Pt? nose, Pt? mouthL, Pt? mouthR, double? smile, double? eyes});

/// Eligibility for recognition: box width in pixels of the image the face was detected and aligned on (the detection image, never an upscaled
/// thumbnail), |head yaw| in degrees. 40 px: the eyes are then about 15 px apart and the aligned crop puts them 35 px apart in 112x112, an upscale
/// of about 2.3; below that the crop is mostly interpolation. On a 2048 px short side this is 2% of it, so faces of about 3% of the width qualify.
/// 0.11.1 used 56 px on the 640px thumbnail (about 9% of its width). Opening values, not tuned on real photos.
const double kFaceMinPx = 40, kFaceMaxYaw = 35;

/// Faces usable for recognition: at least [minW] px wide, not turned too far (null yaw passes), both eyes found. Largest first, at most [max].
List<RawFace> eligibleFaces(List<RawFace> faces, {int max = 6, double minW = kFaceMinPx}) =>
    ([for (final f in faces) if (f.r - f.l >= minW && (f.yaw == null || f.yaw!.abs() <= kFaceMaxYaw) && f.eyeL != null && f.eyeR != null) f]..sort((a, b) => (b.r - b.l).compareTo(a.r - a.l))).take(max).toList();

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
/// Null (not measured) when there were crops and every embedding failed: a run that fails means "not measured", never "no faces". Box normalised by [w] x [h]
/// (the detection image the boxes are in); q = box width in those pixels * [sharp]. Pure.
List<FaceRec>? faceRecsOf(List<RawFace> el, List<int> idx, List<Float32List?> vs, int w, int h, int sharp) {
  if (idx.isNotEmpty && vs.every((v) => v == null)) return null;
  final out = <FaceRec>[];
  for (int k = 0; k < idx.length && k < vs.length; k++) {
    final v = vs[k], f = el[idx[k]]; if (v == null) continue;
    out.add(FaceRec(b: normBox(f.l, f.t, f.r, f.b, w, h), e: quantize(v), smile: f.smile, eyes: f.eyes, q: (f.r - f.l) * sharp));
  }
  return out;
}

double? _eyesOf(double? l, double? r) => (l != null && r != null) ? math.min(l, r) : (l ?? r);

/// Detection settings of [Analyzer.analyze] (dev benchmark): [px] short side of the large image, [accurate] ML Kit mode and [minFace] of the large-image pass,
/// [quickPass] whether the quick pass runs. [par] is not read by [Analyzer.analyze]; callers use it as the number of photos analysed at once. The constructor defaults are the 0.12.0 product (the benchmark's reference); [product] is the 0.12.1 one: no quick pass, two photos at once.
class DetCfg {
  final int px; final bool accurate; final double minFace; final bool quickPass; final int par;
  const DetCfg({this.px = kDetectPx, this.accurate = true, this.minFace = kDetectMinFace, this.quickPass = true, this.par = 1});
  static const product = DetCfg(quickPass: false, par: 2);
  Map<String, dynamic> toJson() => {'px': px, 'accurate': accurate, 'minFace': minFace, 'quickPass': quickPass, 'par': par};
  static DetCfg fromJson(Map<String, dynamic> j) => DetCfg(px: (j['px'] as num?)?.toInt() ?? kDetectPx, accurate: j['accurate'] as bool? ?? true, minFace: (j['minFace'] as num?)?.toDouble() ?? kDetectMinFace, quickPass: j['quickPass'] as bool? ?? true, par: (j['par'] as num?)?.toInt() ?? 1);
}
/// Called once per analysed photo whose detection ran: the faces kept and the size of the image they were found on ([quick]: found by the quick pass).
typedef FacesOut = void Function(List<RawFace> raws, int w, int h, bool quick);

class Analyzer {
  /// The face embedding model, set once by the app. Null or not ok: no embeddings (faceRecs stays null).
  static FaceModel? model;
  /// Photo analysis: accurate mode (ML Kit: "tends to detect more faces"; Euler Y is guaranteed only in it), small faces searched ([kDetectMinFace]).
  static final FaceDetector _det = FaceDetector(options: FaceDetectorOptions(enableClassification: true, enableLandmarks: true, performanceMode: FaceDetectorMode.accurate, minFaceSize: kDetectMinFace));
  /// The quick pass of [analyze] and the book layout focus ([faceUnion]): the 0.11.1 settings, fast.
  static final FaceDetector _detFast = FaceDetector(options: FaceDetectorOptions(enableClassification: true, enableLandmarks: true, performanceMode: FaceDetectorMode.fast, minFaceSize: 0.08));
  /// Large-image detectors by (accurate, minFace, slot), created on first use; the product's key holds [_det]. Quick-pass detectors by slot (0 is [_detFast]).
  static final Map<String, FaceDetector> _dets = {_dk(true, kDetectMinFace, 0): _det};
  static final Map<int, FaceDetector> _quicks = {0: _detFast};
  static String _dk(bool acc, double minFace, int slot) => '$acc|$minFace|$slot';
  static FaceDetector _bigDet(DetCfg c, int slot) => _dets.putIfAbsent(_dk(c.accurate, c.minFace, slot), () => FaceDetector(options: FaceDetectorOptions(enableClassification: true, enableLandmarks: true, performanceMode: c.accurate ? FaceDetectorMode.accurate : FaceDetectorMode.fast, minFaceSize: c.minFace)));
  static FaceDetector _quickDet(int slot) => _quicks.putIfAbsent(slot, () => FaceDetector(options: FaceDetectorOptions(enableClassification: true, enableLandmarks: true, performanceMode: FaceDetectorMode.fast, minFaceSize: 0.08)));
  /// Longest wait for one detection; a hang then counts as a failed detection, not as "no faces".
  static const Duration _detTimeout = Duration(seconds: 30);
  static Future<Directory>? _tmpF;
  /// Test seam: where the temp directory comes from.
  @visibleForTesting static Future<Directory> Function() tmpLookup = getTemporaryDirectory;
  @visibleForTesting static void resetTmpDir() => _tmpF = null;
  @visibleForTesting static Future<Directory> tmpDirForTest() => _tmpDir();
  /// Detection timeouts in a row in this scan per detector slot ([detTimeoutStreak]; a hang on one slot is not ended by results on another) and the first one's text; reset by [newScan].
  static final Map<int, int> _timeouts = {}; static String _firstTimeout = '';
  /// Starts a scan's detection afresh: an earlier scan's timeouts do not skip this one.
  static void newScan() { resetTimeouts(); _tn = 0; _tq = 0; _tBase = 0; _tQuick = 0; _tImg = 0; _tDet = 0; _tPeople = 0; }
  /// Ends the detection timeout streak of every slot ([skipping] reads them); [timing] is left as it is.
  static void resetTimeouts() { _timeouts.clear(); _firstTimeout = ''; }
  /// One detection on [slot] ended: its streak grows on a timeout, otherwise ends ([detTimeoutStreak]).
  @visibleForTesting static void noteDetection(int slot, {required bool timedOut}) { _timeouts[slot] = detTimeoutStreak(_timeouts[slot] ?? 0, timedOut: timedOut); }
  /// The rest of this scan skips detection: some slot reached [kDetTimeoutTrip] timeouts in a row ([detSkip]).
  @visibleForTesting static bool get skipping => _timeouts.values.any(detSkip);
  static int _tn = 0, _tq = 0, _tBase = 0, _tQuick = 0, _tImg = 0, _tDet = 0, _tPeople = 0;
  /// Time spent by [analyze] since [newScan].
  static ScanTiming get timing => (n: _tn, quickN: _tq, base: _tBase, quick: _tQuick, bigImg: _tImg, bigDet: _tDet, people: _tPeople);
  /// One detection on [bytes] through a file of its own (a late native read never sees the next photo); the file is deleted also when the call is abandoned on a timeout (the plugin decodes the file before it queues the detection).
  static Future<List<RawFace>> _detect(FaceDetector d, Uint8List bytes) async {
    final f = File('${(await _tmpDir()).path}/smy_det_${_seq++}.jpg');
    try { await f.writeAsBytes(bytes, flush: true); return [for (final e in await d.processImage(InputImage.fromFilePath(f.path)).timeout(_detTimeout)) _raw(e)]; }
    finally { try { f.deleteSync(); } catch (_) {} }
  }
  static int _seq = 0;
  /// The temp directory, emptied of detection files left by an earlier process (killed between writing and deleting one) on first use.
  static Future<Directory> _tmpDir() => _tmpF ??= _tmpInit();
  static Future<Directory> _tmpInit() async {
    try {
      final d = await tmpLookup();
      try { for (final f in d.listSync()) { if (f is File && f.path.split('/').last.startsWith('smy_det_')) { try { f.deleteSync(); } catch (_) {} } } } catch (_) {}
      return d;
    } catch (_) { _tmpF = null; rethrow; } // a failed lookup is not kept: the next call asks again
  }
  /// Closes and forgets every detector except the two product ones ([_det], [_detFast]); close errors are ignored. For benchmark runs, between settings.
  static Future<void> closeExtra() async {
    final x = <FaceDetector>[]; _dets.removeWhere((k, v) { if (identical(v, _det)) return false; x.add(v); return true; }); _quicks.removeWhere((k, v) { if (identical(v, _detFast)) return false; x.add(v); return true; });
    for (final d in x) { try { await d.close(); } catch (_) {} }
  }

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

  /// Eligible faces aligned (one isolate run, on the detection image [data] the landmarks are in) and embedded (two per model run). A face whose alignment or embedding
  /// fails is skipped; null when the model stops working meanwhile. Box normalised by the detection image size [w] x [h]; q = box width in its pixels * sharpness.
  static Future<List<FaceRec>?> _recs(FaceModel m, Uint8List data, List<RawFace> raws, int w, int h, int sharp) async {
    final el = eligibleFaces(raws); if (el.isEmpty) return [];
    final crops = await _align(data, [for (final f in el) [f.eyeL, f.eyeR, f.nose, f.mouthL, f.mouthR]]);
    final idx = [for (int i = 0; i < el.length; i++) if (crops[i] != null) i];
    final vs = await m.embedAll([for (final i in idx) crops[i]!]);
    if (!m.ok) return null; // the model stopped working (hung or closed): not measured, rather than "no faces"
    return faceRecsOf(el, idx, vs, w, h, sharp);
  }

  /// Gallery thumbnails and ML Kit on this isolate (plugins); pixel maths through Isolate.run. Pixel statistics on the 640px thumbnail (false when it fails:
  /// a failed analysis). Faces: when [DetCfg.quickPass], first the quick pass on that thumbnail ([quickOk]); when it does not run or does not settle the photo, a second thumbnail of [DetCfg.px] short
  /// side ([capPx]) in accurate mode. Smile and eyes come from the prominent faces only. [Shot.dw] x [Shot.dh] is the image the kept faces were found on.
  /// A detection that fails (no image, an ML Kit error, a hang) leaves the faces not measured and keeps [errText] in [Shot.detErr]: never "0 faces".
  /// With a working [model], also the eligible faces with their embeddings ([Shot.faceRecs]); a failure there leaves the other measurements as they are.
  /// With several calls in flight, [timing] sums their overlapping per-photo times (throughput must come from the wall clock) and the timeout streak is kept per slot (any slot at [kDetTimeoutTrip] skips detection for the rest of the scan).
  /// The detection image stays inside this method (the agent gets its own small thumbnails, see _rankThumb in main.dart).
  static Future<bool> analyze(Shot s, {DetCfg cfg = DetCfg.product, int slot = 0, FacesOut? onFaces}) async {
    final sw = Stopwatch()..start(); int lap() { final t = sw.elapsedMilliseconds; sw..reset()..start(); return t; }
    final data = await thumb(s.a, 640); if (data == null) return false;
    final p = await _stats(data); if (p == null) return false;
    _tn++; _tBase += lap();
    s.sharp = p.sharp; s.expo = p.expo; s.hash = p.hash; s.faces = 0; s.smile = null; s.eyes = null; s.faceArea = 0; s.fb = null; s.faceRecs = null; s.dw = 0; s.dh = 0; s.detErr = null;
    if (skipping) { s.detErr = skipText(_firstTimeout); s.score(); return true; } // ML Kit hung in this scan: no image, no call (counts as a failed detection)
    (List<RawFace>, int, int, bool)? cb; // the kept detection, reported to onFaces once settled
    Uint8List? src; List<RawFace>? raws; var timedOut = false; // src: the image the kept faces [raws] were found on
    void fail(Object e) { s.detErr = errText(e); s.faces = 0; s.smile = null; s.eyes = null; s.faceArea = 0; s.fb = null; raws = null; timedOut = e is TimeoutException; if (timedOut && !_timeouts.values.any((v) => v > 0)) _firstTimeout = s.detErr!; }
    void keep(List<RawFace> r, Uint8List im, int w, int h, bool q) { raws = r; src = im; s.dw = w; s.dh = h; final fs = faceSummary(r, w, h); s.faces = fs.faces; s.smile = fs.smile; s.eyes = fs.eyes; s.faceArea = fs.faceArea; s.fb = fs.fb; cb = (r, w, h, q); }
    var quick = false;
    if (cfg.quickPass) {
      try { final q = await _detect(_quickDet(slot), data); if (quickOk(q)) { final z = jpegSize(data); keep(q, data, z?.w ?? p.w, z?.h ?? p.h, true); quick = true; _tq++; } }
      catch (e) { if (e is TimeoutException) fail(e); } // a hang ends detection for this photo; any other quick-pass error leaves the photo to the large image
      _tQuick += lap();
    }
    if (!quick && !timedOut) {
      try {
        final big = await thumb(s.a, capPx(cfg.px, s.a.width, s.a.height), q: kDetectQ); if (big == null) throw StateError('no detection image from the gallery');
        final sz = jpegSize(big); if (sz == null) throw StateError('detection image is not a readable JPEG (${big.length} bytes)');
        s.dw = sz.w; s.dh = sz.h; _tImg += lap();
        keep(await _detect(_bigDet(cfg, slot), big), big, sz.w, sz.h, false);
      } catch (e) { fail(e); }
      _tDet += lap();
    }
    noteDetection(slot, timedOut: timedOut);
    final c = cb; if (c != null && onFaces != null) { try { onFaces(c.$1, c.$2, c.$3, c.$4); } catch (_) {} }
    final m = model, r = raws, im = src;
    if (r != null && im != null && m != null && m.ok) { try { s.faceRecs = await _recs(m, im, r, s.dw, s.dh, s.sharp); } catch (_) {} }
    _tPeople += lap();
    s.score();
    return true;
  }

  /// Face crop for the face screen only: a gallery thumbnail big enough for the face ([cropPx], capped by the original), cropped off the UI isolate.
  /// [fb] is normalised, so it lands on the same place on any thumbnail of the photo.
  static Future<Uint8List?> cropFace(AssetEntity a, List<double> fb) async {
    final data = await thumb(a, capPx(cropPx(fb), a.width, a.height)); if (data == null) return null;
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
    final f = File('${(await _tmpDir()).path}/f.png'); await f.writeAsBytes(png, flush: true);
    final faces = await _detFast.processImage(InputImage.fromFilePath(f.path)); if (faces.isEmpty) return null;
    double l = 1e9, t = 1e9, r = -1, b = -1;
    for (final fc in faces) { final bb = fc.boundingBox; l = math.min(l, bb.left); t = math.min(t, bb.top); r = math.max(r, bb.right); b = math.max(b, bb.bottom); }
    // heads are taller than the detector box: add room above
    final hh = b - t; t -= hh * 0.25;
    return Rect.fromLTRB((l / w).clamp(0.0, 1.0), (t / h).clamp(0.0, 1.0), (r / w).clamp(0.0, 1.0), (b / h).clamp(0.0, 1.0));
  }
}
