import 'package:flutter_test/flutter_test.dart';
import 'package:smileyon_app/analyzer.dart';

void main() {
  test('product settings are today\'s constants', () {
    const c = DetCfg.product;
    expect([c.px, c.accurate, c.minFace, c.quickPass, c.par], [2048, true, 0.02, true, 1]);
  });
  test('json round trip', () {
    const c = DetCfg(px: 1280, accurate: false, minFace: 0.04, quickPass: false, par: 3);
    final d = DetCfg.fromJson(c.toJson());
    expect([d.px, d.accurate, d.minFace, d.quickPass, d.par], [1280, false, 0.04, false, 3]);
  });
}
