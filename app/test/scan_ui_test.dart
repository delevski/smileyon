import 'package:flutter_test/flutter_test.dart';
import 'package:smileyon_app/scan_ui.dart';

void main() {
  test('countLine', () { expect(countLine(1768, 5200), 'נותחו 1,768 מתוך 5,200 תמונות'); expect(countLine(0, 12), 'נותחו 0 מתוך 12 תמונות'); });
  test('pct', () { expect(pct(1768, 5200), 34); expect(pct(0, 0), 0); expect(pct(7, 5), 100); });
  test('etaLine waits for 20 photos of this run', () { expect(etaLine(List.filled(19, 1000), 100, 19), ''); });
  test('etaLine values', () {
    final s = List.filled(30, 1000); // one second a photo
    expect(etaLine(s, 30, 30), 'נשארה פחות מדקה');
    expect(etaLine(s, 70, 30), 'נשארה בערך דקה');
    expect(etaLine(s, 2880, 30), 'נשארו בערך 48 דקות');
    expect(etaLine(s, 3 * 3600, 30), 'נשארו בערך 3 שעות');
  });
  test('etaLine uses only the last 30 photos', () { expect(etaLine([...List.filled(50, 60000), ...List.filled(30, 1000)], 600, 80), 'נשארו בערך 10 דקות'); });
  test('etaLine is empty when nothing is left or the clock went backwards', () { expect(etaLine(List.filled(30, 1000), 0, 30), ''); expect(etaLine(List.filled(30, -5), 100, 30), ''); });
}
