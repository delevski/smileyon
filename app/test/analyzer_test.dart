// Pure parts of the analyzer (no plugins): pixel statistics, face crop bytes, RankRow parsing, Shot <-> cache record. Images are generated in code (demo).
import 'dart:isolate';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smileyon_app/analyzer.dart';
import 'package:smileyon_app/api.dart';
import 'package:smileyon_app/score.dart';
import 'demo.dart';

Uint8List grey(int w, int h) { final im = img.Image(width: w, height: h); img.fill(im, color: img.ColorRgb8(128, 128, 128)); return Uint8List.fromList(img.encodeJpg(im, quality: 95)); }

Uint8List checker(int w, int h, int sq) {
  final im = img.Image(width: w, height: h);
  for (int y = 0; y < h; y++) { for (int x = 0; x < w; x++) { final v = ((x ~/ sq) + (y ~/ sq)).isEven ? 0 : 255; im.setPixelRgb(x, y, v, v, v); } }
  return Uint8List.fromList(img.encodeJpg(im, quality: 95));
}

void main() {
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
