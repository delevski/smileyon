// Pure parts of the analyzer (no plugins): pixel statistics, face crop bytes, face eligibility and landmark slots, RankRow parsing, Shot <-> cache record. Images are generated in code (demo).
import 'dart:isolate';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smileyon_app/analyzer.dart';
import 'package:smileyon_app/api.dart';
import 'package:smileyon_app/cache.dart';
import 'package:smileyon_app/face_align.dart';
import 'package:smileyon_app/people.dart';
import 'package:smileyon_app/score.dart';
import 'demo.dart';

Uint8List grey(int w, int h) { final im = img.Image(width: w, height: h); img.fill(im, color: img.ColorRgb8(128, 128, 128)); return Uint8List.fromList(img.encodeJpg(im, quality: 95)); }

Uint8List checker(int w, int h, int sq) {
  final im = img.Image(width: w, height: h);
  for (int y = 0; y < h; y++) { for (int x = 0; x < w; x++) { final v = ((x ~/ sq) + (y ~/ sq)).isEven ? 0 : 255; im.setPixelRgb(x, y, v, v, v); } }
  return Uint8List.fromList(img.encodeJpg(im, quality: 95));
}

/// Demo face box of width [w] at left [l]; eyes present unless [eyes] is false.
RawFace face(double w, {double l = 0, double? yaw = 0, bool eyes = true, bool oneEye = false}) {
  final Pt e1 = (x: l + w * 0.3, y: w * 0.4), e2 = (x: l + w * 0.7, y: w * 0.4);
  return (l: l, t: 0, r: l + w, b: w, yaw: yaw, eyeL: eyes ? e1 : null, eyeR: eyes && !oneEye ? e2 : null, nose: null, mouthL: null, mouthR: null, smile: null, eyes: null);
}

void main() {
  test('kAnalysisVersion is 4', () { expect(kAnalysisVersion, 4); });

  test('eligibleFaces: width 40 px of the detection image kept, 39 dropped', () {
    expect(kFaceMinPx, 40);
    expect(eligibleFaces([face(39)]), isEmpty);
    expect(eligibleFaces([face(40)]).length, 1);
  });

  test('eligibleFaces at the new scale: six faces each 3% of a 2731x2048 landscape (82 px) or a 2048x2731 portrait (61 px) all qualify; 2% of a portrait (41 px) too, 1.5% (31 px) not', () {
    for (final w in [2731, 2048]) {
      final fs = [for (int i = 0; i < 6; i++) face(w * 0.03, l: i * w * 0.1)];
      expect(eligibleFaces(fs).length, 6, reason: 'width $w');
    }
    expect(eligibleFaces([face(2048 * 0.02)]).length, 1);
    expect(eligibleFaces([face(2048 * 0.015)]), isEmpty);
    expect(eligibleFaces([face(30)], minW: 30).length, 1);
  });

  test('eligibleFaces: |yaw| up to 35 kept, 36 dropped, null yaw kept', () {
    expect(eligibleFaces([face(80, yaw: 36)]), isEmpty);
    expect(eligibleFaces([face(80, yaw: -36)]), isEmpty);
    expect(eligibleFaces([face(80, yaw: 35)]).length, 1);
    expect(eligibleFaces([face(80, yaw: -35)]).length, 1);
    expect(eligibleFaces([face(80, yaw: null)]).length, 1);
  });

  test('eligibleFaces: a face missing an eye is dropped', () {
    expect(eligibleFaces([face(80, oneEye: true)]), isEmpty);
    expect(eligibleFaces([face(80, eyes: false)]), isEmpty);
  });

  test('eligibleFaces: of 8 eligible faces the 6 widest, widest first', () {
    final ws = <double>[60, 90, 70, 120, 57, 100, 80, 110];
    final out = eligibleFaces([for (int i = 0; i < ws.length; i++) face(ws[i], l: i * 130.0)]);
    expect([for (final f in out) f.r - f.l], [120, 110, 100, 90, 80, 70]);
    expect(eligibleFaces([for (final w in ws) face(w)], max: 2).length, 2);
  });

  test('faceSlots: left and right by x, whatever the names say; non-finite points dropped', () {
    final s = faceSlots(eyeA: (x: 70, y: 40), eyeB: (x: 30, y: 41), nose: (x: 50, y: 60), mouthA: (x: 65, y: 81), mouthB: (x: 35, y: 80));
    expect(s, [(x: 30.0, y: 41.0), (x: 70.0, y: 40.0), (x: 50.0, y: 60.0), (x: 35.0, y: 80.0), (x: 65.0, y: 81.0)]);
    final t = faceSlots(eyeA: (x: 70, y: 40), eyeB: (x: 30, y: 40), nose: (x: 50, y: double.infinity), mouthA: null, mouthB: (x: 35, y: 81));
    expect(t, [(x: 30.0, y: 40.0), (x: 70.0, y: 40.0), null, (x: 35.0, y: 81.0), null]); // a lone mouth corner goes by x against the eyes' middle
    final u = faceSlots(eyeA: (x: 30, y: 40), eyeB: (x: double.nan, y: 40), nose: null, mouthA: (x: 66, y: 80), mouthB: null);
    expect(u, [(x: 30.0, y: 40.0), null, null, null, null]); // one eye: not eligible anyway, a lone mouth corner has no side
  });

  test('alignFaces: one crop per landmark set; a bad set (NaN, coincident eyes) gives null for that face only', () {
    final b = checker(320, 240, 8);
    const List<Pt?> good = [(x: 140.0, y: 100.0), (x: 180.0, y: 100.0), (x: 160.0, y: 120.0), (x: 145.0, y: 140.0), (x: 175.0, y: 140.0)];
    const List<Pt?> nan = [(x: double.nan, y: 100.0), (x: 180.0, y: 100.0), null, null, null];
    const List<Pt?> same = [(x: 150.0, y: 100.0), (x: 150.0, y: 100.0), null, null, null];
    final out = alignFaces(b, [good, nan, same, good]);
    expect(out.length, 4);
    expect(out[0]!.length, 112 * 112 * 3); expect(out[1], isNull); expect(out[2], isNull); expect(out[3], out[0]);
    expect(alignFaces(Uint8List.fromList([1, 2, 3]), [good]), [null]);
  });

  test('faceRecsOf: a failed embedding skips its face; every embedding failed means not measured (null), no crop means no faces', () {
    final el = [face(100), face(80, l: 200)], v = demoVector(0, 1);
    final one = faceRecsOf(el, [0, 1], [null, v], 640, 480, 50)!;
    expect(one.length, 1); expect(one.single.b, [200 / 640, 0, 280 / 640, 80 / 480]); expect(one.single.q, 80 * 50);
    expect(faceRecsOf(el, [0, 1], [null, null], 640, 480, 50), isNull);
    expect(faceRecsOf(el, [1], [null], 640, 480, 50), isNull);
    expect(faceRecsOf(el, const [], const [], 640, 480, 50), isEmpty);
    expect(faceRecsOf(el, [0, 1], [v, v], 640, 480, 50)!.length, 2);
  });

  test('demo shots (fictional) carry face records that cluster into five people with different photo counts', () {
    final shots = [for (int n = 0; n < 12; n++) demoShot(n, 2024)], p = People();
    for (final x in shots) { expect(x.faceRecs!.length, x.faces); p.add(x.a.id, x.faceRecs!); }
    p.finish();
    final ids = {for (final x in shots) ...p.peopleIn(x.a.id)};
    expect(ids.length, 5);
    final counts = {for (final id in ids) p.photosOf(id).length};
    expect(counts.length, greaterThan(2));
  });

  test('pixelStats of a flat grey image: no sharpness, real size', () {
    final p = pixelStats(grey(320, 240))!;
    expect(p.sharp, 0); expect(p.w, 320); expect(p.h, 240);
  });

  test('pixelStats of a checkerboard is sharp', () {
    expect(pixelStats(checker(320, 240, 8))!.sharp, greaterThan(60));
  });

  test('pixelStats hash is stable; undecodable bytes give null', () {
    final b = checker(320, 240, 8);
    expect(pixelStats(b)!.hash, pixelStats(b)!.hash);
    expect(pixelStats(Uint8List.fromList([1, 2, 3])), isNull);
  });

  test('pixelStats and cropFaceBytes give the same result through Isolate.run', () async {
    final b = checker(320, 240, 8);
    expect(await Isolate.run(() => pixelStats(b)), pixelStats(b));
    expect(await Isolate.run(() => cropFaceBytes(b, [0.25, 0.25, 0.75, 0.75])), cropFaceBytes(b, [0.25, 0.25, 0.75, 0.75]));
  });

  test('cropFaceBytes: 192px wide crop, null for an empty box', () {
    final b = grey(400, 400);
    final c = cropFaceBytes(b, [0.25, 0.25, 0.75, 0.75]);
    expect(c, isNotNull); expect(img.decodeImage(c!)!.width, 192);
    expect(cropFaceBytes(b, [0.5, 0.5, 0.5, 0.5]), isNull);
  });

  test('RankRow.fromJson: missing smile and eyes are null, present ones kept', () {
    final a = RankRow.fromJson({'i': 1, 'score': 80});
    expect(a.smile, isNull); expect(a.eyes, isNull); expect(a.score, 80); expect(a.match, 0);
    final b = RankRow.fromJson({'i': 1, 'score': 80, 'smile': 0, 'eyes': 55});
    expect(b.smile, 0); expect(b.eyes, 55);
  });

  test('Shot.toRec then apply restores the measurements and tech', () {
    final src = demoShot(5, 2024)..smile = null..eyes = 0.7..faceArea = 0.12..fb = [0.1, 0.2, 0.4, 0.6];
    final fresh = demoShot(9, 2023)..fb = null; // different demo values, same 4000x3000 source size
    fresh.apply(src.toRec());
    expect([fresh.sharp, fresh.expo, fresh.faces, fresh.hash, fresh.eyes, fresh.faceArea, fresh.fb], [src.sharp, src.expo, src.faces, src.hash, 0.7, 0.12, [0.1, 0.2, 0.4, 0.6]]);
    expect(fresh.smile, isNull);
    expect(fresh.tech, techScore(sharp: src.sharp, expo: src.expo, faces: src.faces, smile: null, eyes: 0.7, big: true));
    src.apply(src.toRec()); expect(fresh.tech, src.tech);
  });
}
