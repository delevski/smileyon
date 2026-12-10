// Face alignment: similarity transform to the 112 template and the warp. Images are generated in code (demo).
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smileyon_app/face_align.dart';

List<Pt> moved(double deg, double s, double dx, double dy) {
  final c = cos(deg * pi / 180), n = sin(deg * pi / 180);
  return [for (final p in kTemplate112) (x: s * (c * (p.x - 56) - n * (p.y - 56)) + 56 + dx, y: s * (n * (p.x - 56) + c * (p.y - 56)) + 56 + dy)];
}

Pt apply(({double a, double b, double tx, double ty}) t, Pt p) => (x: t.a * p.x - t.b * p.y + t.tx, y: t.b * p.x + t.a * p.y + t.ty);

void main() {
  test('template onto itself is the identity', () {
    final t = similarity(kTemplate112)!;
    expect(t.a, closeTo(1, 1e-6)); expect(t.b, closeTo(0, 1e-6)); expect(t.tx, closeTo(0, 1e-6)); expect(t.ty, closeTo(0, 1e-6));
  });

  test('rotated, scaled and shifted template maps back onto the template', () {
    final src = moved(20, 2, 30, 10); final t = similarity(src)!;
    for (int i = 0; i < 5; i++) { final q = apply(t, src[i]); expect(q.x, closeTo(kTemplate112[i].x, 0.01)); expect(q.y, closeTo(kTemplate112[i].y, 0.01)); }
  });

  test('two eyes alone are enough', () {
    final src = moved(20, 2, 30, 10); final t = similarity([src[0], src[1], null, null, null])!;
    for (int i = 0; i < 2; i++) { final q = apply(t, src[i]); expect(q.x, closeTo(kTemplate112[i].x, 0.01)); expect(q.y, closeTo(kTemplate112[i].y, 0.01)); }
  });

  test('the nose slot is never used: the fit comes from the eyes and the mouth corners only', () {
    final src = moved(15, 1.5, 20, -5), off = [src[0], src[1], (x: src[2].x + 40, y: src[2].y - 30), src[3], src[4]];
    final a = similarity(src)!, b = similarity(off)!, c = similarity([src[0], src[1], null, src[3], src[4]])!;
    for (final t in [b, c]) { expect(t.a, closeTo(a.a, 1e-9)); expect(t.b, closeTo(a.b, 1e-9)); expect(t.tx, closeTo(a.tx, 1e-9)); expect(t.ty, closeTo(a.ty, 1e-9)); }
    // eyes and mouth of one face, a nose point far off (as ML Kit's nose base sits below the template's nose tip): eyes and mouth still land exactly on the template
    for (final i in [0, 1, 3, 4]) { final q = apply(b, off[i]); expect(q.x, closeTo(kTemplate112[i].x, 0.01)); expect(q.y, closeTo(kTemplate112[i].y, 0.01)); }
  });

  test('one mouth corner is used when the other is missing', () {
    final src = moved(-10, 1.2, 5, 5), t = similarity([src[0], src[1], null, src[3], null])!;
    for (final i in [0, 1, 3]) { final q = apply(t, src[i]); expect(q.x, closeTo(kTemplate112[i].x, 0.01)); expect(q.y, closeTo(kTemplate112[i].y, 0.01)); }
  });

  test('a missing or coincident eye gives null', () {
    final src = moved(0, 1, 0, 0);
    expect(similarity([null, src[1], src[2], src[3], src[4]]), isNull);
    expect(similarity([src[0], null, src[2], src[3], src[4]]), isNull);
    expect(similarity([src[0], src[0], null, null, null]), isNull);
  });

  test('alignFace returns 112*112*3 bytes with the face area in the centre', () {
    final im = img.Image(width: 400, height: 400); img.fill(im, color: img.ColorRgb8(0, 0, 0));
    for (int y = 60; y < 284; y++) { for (int x = 80; x < 304; x++) { im.setPixelRgb(x, y, 255, 0, 0); } }
    final out = alignFace(im, moved(0, 2, 136, 116))!;
    expect(out.length, 37632);
    final o = (56 * 112 + 56) * 3; expect(out[o], greaterThan(200)); expect(out[o + 1], lessThan(50)); expect(out[o + 2], lessThan(50));
  });

  test('alignFace with a null eye returns null', () {
    final im = img.Image(width: 50, height: 50); final src = moved(0, 1, 0, 0);
    expect(alignFace(im, [null, src[1], src[2], src[3], src[4]]), isNull);
  });
}
