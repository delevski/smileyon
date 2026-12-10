// FaceModel: load, output shape, stability and failure paths. Images are generated in code (demo); no real faces.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:smileyon_app/face_model.dart';

/// Demo image: a 112x112 RGB gradient, [seed] shifts the pattern.
Uint8List gradient({int seed = 0}) {
  final b = Uint8List(kFaceIn * kFaceIn * 3);
  for (int y = 0; y < kFaceIn; y++) {
    for (int x = 0; x < kFaceIn; x++) {
      final i = (y * kFaceIn + x) * 3;
      b[i] = (x * 2 + seed) & 255; b[i + 1] = (y * 2) & 255; b[i + 2] = (x + y + seed * 3) & 255;
    }
  }
  return b;
}

/// Demo image: a 112x112 coloured checkerboard, unlike the gradient.
Uint8List checker() {
  final b = Uint8List(kFaceIn * kFaceIn * 3);
  for (int y = 0; y < kFaceIn; y++) {
    for (int x = 0; x < kFaceIn; x++) {
      final i = (y * kFaceIn + x) * 3, on = ((x ~/ 14) + (y ~/ 14)).isEven;
      b[i] = on ? 230 : 20; b[i + 1] = on ? 40 : 200; b[i + 2] = on ? 90 : 160;
    }
  }
  return b;
}

double dot(Float32List a, Float32List b) { double s = 0; for (int i = 0; i < a.length; i++) { s += a[i] * b[i]; } return s; }

void main() {
  final modelBytes = File('assets/models/mobile_facenet.tflite').readAsBytesSync();
  FaceModel? m;
  setUpAll(() async { m = await FaceModel.load(bytes: modelBytes); });
  tearDownAll(() { m?.close(); });

  test('the model file loads', () { expect(m!.ok, isTrue); });

  test('a gradient image gives a unit-length vector of kFaceDim', () async {
    final v = await m!.embed(gradient());
    expect(v, isNotNull); expect(v!.length, kFaceDim);
    expect(math.sqrt(dot(v, v)), closeTo(1, 1e-3));
  });

  test('the same image twice gives the same vector, a different image a different one', () async {
    final a = await m!.embed(gradient()), b = await m!.embed(gradient()), c = await m!.embed(checker());
    expect(a, isNotNull); expect(b, isNotNull); expect(c, isNotNull);
    for (int i = 0; i < kFaceDim; i++) { expect(b![i], closeTo(a![i], 1e-6)); }
    expect(dot(a!, c!), lessThan(0.999));
  });

  test('embedAll pairs crops: two different crops (and an odd third) match embed one by one', () async {
    final crops = [gradient(), checker(), gradient(seed: 40)];
    final all = await m!.embedAll(crops);
    expect(all.length, 3);
    for (int k = 0; k < crops.length; k++) {
      final one = await m!.embed(crops[k]);
      expect(all[k], isNotNull); expect(one, isNotNull);
      for (int i = 0; i < kFaceDim; i++) { expect(all[k]![i], closeTo(one![i], 1e-4)); }
    }
    expect(await m!.embedAll(const []), isEmpty);
  });

  test('embedAll: a wrong-length crop gives null in its slot only', () async {
    final all = await m!.embedAll([gradient(), Uint8List(5), checker()]);
    expect(all[0], isNotNull); expect(all[1], isNull); expect(all[2], isNotNull);
  });

  test('broken model bytes: ok is false and embed returns null', () async {
    final bad = await FaceModel.load(bytes: Uint8List(10));
    expect(bad.ok, isFalse);
    expect(await bad.embed(gradient()), isNull);
    expect(await bad.embedAll([gradient(), checker()]), [null, null]);
    bad.close();
  });

  test('a model that loads but whose self-test run gives nothing is not ok', () async {
    final bad = await FaceModel.load(bytes: modelBytes, probe: Uint8List(5)); // a crop the run cannot take stands in for a failing run
    expect(bad.ok, isFalse);
    expect(await bad.embed(gradient()), isNull);
    expect(await bad.embedAll([gradient()]), [null]);
  });

  test('wrong input length: embed returns null', () async {
    expect(await m!.embed(Uint8List(5)), isNull);
  });
}
