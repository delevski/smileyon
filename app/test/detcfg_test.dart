import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:smileyon_app/analyzer.dart';

void main() {
  test('the product analyses two photos at once without the quick pass', () {
    expect(DetCfg.product.quickPass, false); expect(DetCfg.product.par, 2);
    expect(DetCfg.product.px, 2048); expect(DetCfg.product.accurate, true); expect(DetCfg.product.minFace, 0.02);
    expect(const DetCfg().quickPass, true); expect(const DetCfg().par, 1); // the benchmark's reference stays the 0.12.0 product
  });
  test('json round trip', () {
    const c = DetCfg(px: 1280, accurate: false, minFace: 0.04, quickPass: false, par: 3);
    final d = DetCfg.fromJson(c.toJson());
    expect([d.px, d.accurate, d.minFace, d.quickPass, d.par], [1280, false, 0.04, false, 3]);
  });
  test('temp directory prepared once, concurrent first calls share it', () async {
    final d = Directory.systemTemp.createTempSync('smy_tmp_');
    final left = File('${d.path}/smy_det_x.jpg')..writeAsBytesSync([1]);
    var calls = 0; final gate = Completer<void>();
    Analyzer.tmpLookup = () async { calls++; await gate.future; return d; };
    Analyzer.resetTmpDir();
    File? mine;
    final a = Analyzer.tmpDirForTest().then((x) { mine = File('${x.path}/smy_det_a.jpg')..writeAsBytesSync([2]); return x; });
    final b = Analyzer.tmpDirForTest().then((x) => mine!.existsSync());
    gate.complete();
    await a; final stillThere = await b;
    expect(calls, 1); expect(left.existsSync(), isFalse); expect(stillThere, isTrue);
    await Analyzer.tmpDirForTest(); expect(calls, 1);
    Analyzer.resetTmpDir(); d.deleteSync(recursive: true);
  });
}
