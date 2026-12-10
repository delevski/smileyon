import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smileyon_app/layout_fit.dart';

// Synthetic shapes only: no photos.
void main() {
  const slotTall = Rect.fromLTWH(10, 20, 300, 600), slotWide = Rect.fromLTWH(0, 0, 600, 300);
  test('the box is always the slot', () {
    for (final s in [slotTall, slotWide, const Rect.fromLTWH(0, 0, 400, 400)]) {
      for (final a in [0.4, 0.75, 1.0, 1.5, 2.5]) {
        for (final f in [null, const Rect.fromLTWH(0.0, 0.3, 0.2, 0.2), const Rect.fromLTWH(0.05, 0.1, 0.9, 0.5)]) {
          expect(fitBox(s, PhotoInfo(a, f)).rect, s, reason: 'slot $s aspect $a face $f');
        }
      }
    }
  });
  test('no face: centred, crop is the lost area', () {
    final f = fitBox(slotTall, const PhotoInfo(2.0, null)); // slot 0.5, photo 2.0: a quarter of the width is visible
    expect(f.ax, 0); expect(f.ay, 0); expect(f.crop, closeTo(0.75, 1e-9)); expect(f.cut, isFalse);
  });
  test('a face that fits is kept inside the window', () {
    final f = fitBox(slotTall, const PhotoInfo(2.0, Rect.fromLTWH(0.80, 0.3, 0.10, 0.2))); // window 0.25 wide
    expect(f.cut, isFalse); expect(f.ax, greaterThan(0.5)); expect(f.ax, lessThanOrEqualTo(1));
  });
  test('a face that fits in a wide slot is kept inside the window vertically', () {
    final f = fitBox(slotWide, const PhotoInfo(0.5, Rect.fromLTWH(0.3, 0.05, 0.2, 0.10))); // window 0.25 tall
    expect(f.cut, isFalse); expect(f.ay, lessThan(-0.5)); expect(f.ay, greaterThanOrEqualTo(-1)); expect(f.ax, 0);
  });
  test('faces wider than the window: cut, centred on them', () {
    final f = fitBox(slotTall, const PhotoInfo(2.0, Rect.fromLTWH(0.1, 0.3, 0.8, 0.2)));
    expect(f.cut, isTrue); expect(f.ax, closeTo(0, 1e-9));
  });
  test('same shape: nothing cropped', () { final f = fitBox(slotWide, const PhotoInfo(2.0, null)); expect(f.crop, closeTo(0, 1e-9)); });
  test('a cut face costs more than any crop', () {
    final cut = fitBox(slotTall, const PhotoInfo(2.0, Rect.fromLTWH(0.1, 0.3, 0.8, 0.2))), plain = fitBox(slotTall, const PhotoInfo(2.5, null));
    expect(fitCost(cut), greaterThan(fitCost(plain) + 4));
  });
  test('broken input does not throw', () {
    for (final a in [0.0, double.nan, double.infinity, -1.0]) { final f = fitBox(slotTall, PhotoInfo(a, null)); expect(f.rect, slotTall); expect(f.ax.isFinite && f.ay.isFinite && f.crop.isFinite, isTrue, reason: 'aspect $a'); }
    final z = fitBox(Rect.zero, const PhotoInfo(1.5, null)); expect(z.ax.isFinite && z.ay.isFinite && z.crop.isFinite, isTrue);
  });
}
