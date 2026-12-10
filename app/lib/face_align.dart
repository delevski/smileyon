// Face alignment for the embedding model: similarity transform from detected landmarks to the standard 112x112 template, and the warp that produces the crop.
import 'dart:math';
import 'dart:typed_data';
import 'package:image/image.dart' as img;

typedef Pt = ({double x, double y});

// order: eye on the image's left, eye on the image's right, nose, mouth corner on the image's left, mouth corner on the image's right
const List<Pt> kTemplate112 = [(x: 38.2946, y: 51.6963), (x: 73.5318, y: 51.5014), (x: 56.0252, y: 71.7366), (x: 41.5493, y: 92.3655), (x: 70.7299, y: 92.2041)];

/// Least-squares similarity src -> template over the non-null eyes and mouth corners: x' = a*x - b*y + tx, y' = b*x + a*y + ty.
/// The nose slot (index 2) is never used: ML Kit gives the base of the nose, the template holds the nose tip, so it would bias every crop.
/// Null when either eye is missing or the eyes coincide.
({double a, double b, double tx, double ty})? similarity(List<Pt?> src) {
  if (src.length < 2 || src[0] == null || src[1] == null) return null;
  final e0 = src[0]!, e1 = src[1]!;
  if ((e0.x - e1.x).abs() < 1e-9 && (e0.y - e1.y).abs() < 1e-9) return null;
  final s = <Pt>[], t = <Pt>[];
  for (int i = 0; i < src.length && i < kTemplate112.length; i++) { final p = src[i]; if (p != null && i != 2) { s.add(p); t.add(kTemplate112[i]); } }
  final n = s.length; double msx = 0, msy = 0, mtx = 0, mty = 0;
  for (int i = 0; i < n; i++) { msx += s[i].x; msy += s[i].y; mtx += t[i].x; mty += t[i].y; }
  msx /= n; msy /= n; mtx /= n; mty /= n;
  double num1 = 0, num2 = 0, den = 0;
  for (int i = 0; i < n; i++) {
    final sx = s[i].x - msx, sy = s[i].y - msy, tx = t[i].x - mtx, ty = t[i].y - mty;
    num1 += sx * tx + sy * ty; num2 += sx * ty - sy * tx; den += sx * sx + sy * sy;
  }
  if (den < 1e-12) return null;
  final a = num1 / den, b = num2 / den;
  return (a: a, b: b, tx: mtx - (a * msx - b * msy), ty: mty - (b * msx + a * msy));
}

/// 112*112*3 RGB bytes (row-major, R,G,B per pixel) of the face warped to the template; bilinear, pixels outside the image black. Null when similarity is null.
Uint8List? alignFace(img.Image im, List<Pt?> landmarks) {
  final t = similarity(landmarks); if (t == null) return null;
  final det = t.a * t.a + t.b * t.b; if (det < 1e-12) return null;
  final out = Uint8List(112 * 112 * 3); final w = im.width, h = im.height;
  List<num> px(int x, int y) { if (x < 0 || y < 0 || x >= w || y >= h) return const [0, 0, 0]; final p = im.getPixel(x, y); return [p.r, p.g, p.b]; }
  int o = 0;
  for (int v = 0; v < 112; v++) {
    for (int u = 0; u < 112; u++) {
      final du = u - t.tx, dv = v - t.ty;
      final sx = (t.a * du + t.b * dv) / det, sy = (-t.b * du + t.a * dv) / det;
      final x0 = sx.floor(), y0 = sy.floor(), fx = sx - x0, fy = sy - y0;
      final p00 = px(x0, y0), p10 = px(x0 + 1, y0), p01 = px(x0, y0 + 1), p11 = px(x0 + 1, y0 + 1);
      for (int c = 0; c < 3; c++) {
        final val = (p00[c] * (1 - fx) + p10[c] * fx) * (1 - fy) + (p01[c] * (1 - fx) + p11[c] * fx) * fy;
        out[o++] = max(0, min(255, val.round()));
      }
    }
  }
  return out;
}
