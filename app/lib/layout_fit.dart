import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/painting.dart';
import 'analyzer.dart';

/// Aspect ratio (after EXIF rotation) and the face area (normalised 0..1, null when no face was found) of one photo.
class PhotoInfo { final double aspect; final Rect? focus; const PhotoInfo(this.aspect, this.focus); }

final Expando<PhotoInfo> _cache = Expando<PhotoInfo>();
bool kDetectFaces = true;
const PhotoInfo kUnknown = PhotoInfo(0.75, null);

PhotoInfo? infoOf(Uint8List? b) => b == null ? null : _cache[b];

Future<PhotoInfo> _compute(Uint8List b) async {
  try {
    final codec = await ui.instantiateImageCodec(b, targetWidth: 480);
    final fr = await codec.getNextFrame(); final im = fr.image; final w = im.width, h = im.height;
    Rect? focus;
    if (kDetectFaces) try { final bd = await im.toByteData(format: ui.ImageByteFormat.png); focus = await Analyzer.faceUnion(bd!.buffer.asUint8List(), w, h).timeout(const Duration(seconds: 6)); } catch (_) {}
    im.dispose(); codec.dispose();
    return PhotoInfo(w / h, focus);
  } catch (_) { return kUnknown; }
}

/// Reads orientation and faces for every photo not seen yet. Returns true when something new was learned.
Future<bool> prepInfos(List<Uint8List?> bs) async {
  bool any = false;
  for (final b in bs) { if (b == null || b.isEmpty || _cache[b] != null) continue; _cache[b] = await _compute(b); any = true; }
  return any;
}

class Fit { final Rect rect; final double ax, ay, crop, boxFrac; const Fit(this.rect, this.ax, this.ay, this.crop, this.boxFrac); }

const double kMaxCrop = 0.20;

/// Places a photo of aspect [a] into [slot]. Tries to fill the whole slot with a crop of at most 20% that keeps every face inside.
/// When that is impossible the box shrinks toward the photo's own shape (centered), so nothing important is cut and no grey gap is drawn.
Fit fitBox(Rect slot, PhotoInfo info) {
  final a = info.aspect, s = slot.width / slot.height;
  Rect? f = info.focus; if (f != null) { final m = 0.04; f = Rect.fromLTRB((f.left - m).clamp(0.0, 1.0), (f.top - m).clamp(0.0, 1.0), (f.right + m).clamp(0.0, 1.0), (f.bottom + m).clamp(0.0, 1.0)); }
  Fit? last;
  for (final t in const [0.0, 0.2, 0.4, 0.6, 0.8, 1.0]) {
    final b = s + (a - s) * t;
    final double bw, bh;
    if (b >= s) { bw = slot.width; bh = slot.width / b; } else { bh = slot.height; bw = slot.height * b; }
    final box = Rect.fromCenter(center: slot.center, width: bw, height: bh);
    double vw = 1, vh = 1; if (a > b) { vw = b / a; } else { vh = a / b; }
    final crop = 1 - vw * vh;
    double ox = (1 - vw) / 2, oy = (1 - vh) / 2; bool ok = true;
    if (f != null) {
      if (vw < 1) { ox = (f.center.dx - vw / 2).clamp(0.0, 1 - vw); if (f.left < ox - 1e-6 || f.right > ox + vw + 1e-6) ok = false; }
      if (vh < 1) { oy = (f.center.dy - vh / 2).clamp(0.0, 1 - vh); if (f.top < oy - 1e-6 || f.bottom > oy + vh + 1e-6) ok = false; }
    }
    final ax = vw < 1 ? (ox / (1 - vw)) * 2 - 1 : 0.0, ay = vh < 1 ? (oy / (1 - vh)) * 2 - 1 : 0.0;
    final fit = Fit(box, ax, ay, crop, (bw * bh) / (slot.width * slot.height));
    last = fit;
    if (ok && crop <= kMaxCrop) return fit;
  }
  return last!;
}

/// Lower is better: unused slot area plus cropped area.
double fitCost(Fit f) => (1 - f.boxFrac) + f.crop;

void seedInfo(Uint8List b, double aspect) { _cache[b] = PhotoInfo(aspect, null); }
