// Face embedding model: turns an aligned 112x112 RGB face crop into a unit-length vector.
//
// This is the only file that knows the model's file name, input layout, normalisation
// and output size. To replace the model, change this file and assets/models/ only.
//
// Model: MobileFaceNet, Qualcomm AI Hub export v0.68.0, "tflite-float" (face_recognizer.tflite
// from mobile_facenet-tflite-float.zip). Source, hash and licence notes: assets/models/SOURCE.txt.
// The training-data licence is not cleared for commercial distribution; the model is replaceable.
//
// Interface, read from the file's tensors (TFL3 flatbuffer, one subgraph, all float32,
// no quantisation, builtin ops only) and from qai_hub_models/models/mobile_facenet/model.py:
//   inputs  img1, img2: float32 [1, 3, 112, 112]  (NCHW, channels R, G, B, values in [0, 1])
//   output  embeddings: float32 [2, 128]          (row 0 = img1, row 1 = img2, not normalised)
// Inside the graph: ImageNet mean/std normalisation (mean 0.485/0.456/0.406, std 0.229/0.224/0.225),
// and a horizontal-flip test-time augmentation (embedding = f(img) + f(flip(img))). So the caller
// only scales bytes to [0, 1]; no mean/std here. The export takes two faces per call (it was
// built for verification pairs); embedAll() fills both slots with two crops (an odd last crop
// with itself), embed() puts the same crop in both slots and reads row 0.
// Expected crop: aligned to the 5-point template of the export's app.py (warp_and_crop_face,
// inner_padding_factor 0.25, default_square), RGB order. The app fits it from the eyes and mouth
// corners only (face_align.dart: ML Kit's nose landmark is the nose base, not the template's tip).
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_litert/flutter_litert.dart';

/// Identity of the stored vectors (model and alignment), compared by FaceStore.load: another id drops the stored faces.
/// '-a3' (0.11.2): landmarks and aligned crops from the large detection image (kDetectPx, accurate mode), so other faces qualify and face keys
/// ('asset#index') of the same photo name other faces; '-a2' (0.11.1): alignment without the nose point on the 640px thumbnail;
/// 0.11.0 stored 'qc-mobilefacenet-0.68.0-float' (nose-based). Never mixed.
const String kFaceModelId = 'qc-mobilefacenet-0.68.0-float-a3';
const int kFaceIn = 112, kFaceDim = 128;
const String _kAsset = 'assets/models/mobile_facenet.tflite';
const Duration _kRunTimeout = Duration(seconds: 30);

class FaceModel {
  FaceModel._(this._interp, this._iso);
  Interpreter? _interp;
  IsolateInterpreter? _iso;
  Future<void> _tail = Future.value();
  bool _closed = false, _hung = false;

  /// Loads the model from the asset, or from [bytes] when given (tests), then runs one self-test
  /// [embed] on a generated crop ([probe] replaces it in tests). Never throws and never hangs (the
  /// self-test run is bounded by the run timeout): on any failure, a self-test included, the returned
  /// model has ok == false, so a model that loads but cannot run is treated like one that did not load.
  static Future<FaceModel> load({Uint8List? bytes, @visibleForTesting Uint8List? probe}) async {
    Interpreter? interp;
    FaceModel m;
    try {
      final b = bytes ?? (await rootBundle.load(_kAsset)).buffer.asUint8List();
      interp = Interpreter.fromBuffer(b);
      interp.allocateTensors();
      if (!_shapesOk(interp)) { interp.close(); return FaceModel._(null, null); }
      final iso = await IsolateInterpreter.create(address: interp.address, debugName: 'FaceModel');
      m = FaceModel._(interp, iso);
    } catch (_) {
      try { interp?.close(); } catch (_) {}
      return FaceModel._(null, null);
    }
    Float32List? v;
    try { v = await m.embed(probe ?? _probe()); } catch (_) { v = null; }
    if (v == null) m.close(); // after a hang close() leaves the interpreter alone (see close)
    return m;
  }

  /// Self-test crop: a 112x112 RGB gradient (generated, not a face).
  static Uint8List _probe() {
    final b = Uint8List(kFaceIn * kFaceIn * 3);
    for (int y = 0, i = 0; y < kFaceIn; y++) {
      for (int x = 0; x < kFaceIn; x++, i += 3) { b[i] = x * 2; b[i + 1] = y * 2; b[i + 2] = x + y; }
    }
    return b;
  }

  static bool _shapesOk(Interpreter it) {
    final ins = it.getInputTensors(), outs = it.getOutputTensors();
    const inShape = [1, 3, kFaceIn, kFaceIn];
    bool same(List<int> a, List<int> b) => a.length == b.length && List.generate(a.length, (i) => a[i] == b[i]).every((e) => e);
    return ins.length == 2 && outs.length == 1 &&
        ins.every((t) => t.type == TensorType.float32 && same(t.shape, inShape)) &&
        outs[0].type == TensorType.float32 && same(outs[0].shape, const [2, kFaceDim]);
  }

  /// False when loading failed, after close(), or after a run hung.
  bool get ok => _iso != null && !_closed && !_hung;

  /// [rgb112]: kFaceIn*kFaceIn*3 bytes, row-major, R G B per pixel, an aligned face crop.
  /// Returns a unit-length vector of kFaceDim, or null on any failure. Runs off the UI isolate.
  Future<Float32List?> embed(Uint8List rgb112) {
    if (!ok || rgb112.length != kFaceIn * kFaceIn * 3) return Future.value(null);
    return _queue(rgb112, rgb112).then((r) => r.$1);
  }

  /// Like [embed] for several crops, two per model run (an odd last crop runs with itself), so n crops
  /// cost about n/2 runs. One result per crop, in order; null where that crop failed. Never throws.
  Future<List<Float32List?>> embedAll(List<Uint8List> crops) async {
    final out = List<Float32List?>.filled(crops.length, null);
    final good = [for (int i = 0; i < crops.length; i++) if (crops[i].length == kFaceIn * kFaceIn * 3) i];
    for (int k = 0; k < good.length && ok; k += 2) {
      final a = good[k], b = k + 1 < good.length ? good[k + 1] : a;
      final r = await _queue(crops[a], crops[b]);
      out[a] = r.$1; if (b != a) out[b] = r.$2;
    }
    return out;
  }

  Future<(Float32List?, Float32List?)> _queue(Uint8List a, Uint8List b) {
    final r = _tail.then((_) => _run(a, b));
    _tail = r.then((_) {}, onError: (_) {});
    return r;
  }

  static Float32List _planes(Uint8List rgb) {
    const plane = kFaceIn * kFaceIn;
    final x = Float32List(3 * plane);
    for (int p = 0, i = 0; p < plane; p++, i += 3) {
      x[p] = rgb[i] / 255.0; x[plane + p] = rgb[i + 1] / 255.0; x[2 * plane + p] = rgb[i + 2] / 255.0;
    }
    return x;
  }

  static Float32List? _unit(Float32List out, int row) {
    final v = Float32List.sublistView(out, row * kFaceDim, (row + 1) * kFaceDim);
    double s = 0;
    for (final e in v) { s += e * e; }
    final n = math.sqrt(s);
    if (!n.isFinite || n < 1e-6) return null;
    return Float32List.fromList([for (final e in v) e / n]);
  }

  /// One model run: crop [a] in slot img1, crop [b] in slot img2. Both results null on any failure.
  Future<(Float32List?, Float32List?)> _run(Uint8List a, Uint8List b) async {
    if (!ok) return (null, null);
    try {
      final xa = _planes(a), xb = identical(a, b) ? xa : _planes(b);
      final out = Float32List(2 * kFaceDim);
      await _iso!.runForMultipleInputs([xa, xb], {0: out}).timeout(_kRunTimeout);
      return (_unit(out, 0), _unit(out, 1));
    } on TimeoutException {
      _hung = true; // the native run may still be going: never free the interpreter under it
      return (null, null);
    } catch (_) {
      return (null, null);
    }
  }

  /// Frees the model once queued runs finish. Safe to call more than once.
  void close() {
    if (_closed) return;
    _closed = true;
    final iso = _iso, interp = _interp;
    _iso = null; _interp = null;
    _tail.whenComplete(() async {
      try { await iso?.close(); } catch (_) {}
      if (!_hung) { try { interp?.close(); } catch (_) {} }
    });
  }
}
