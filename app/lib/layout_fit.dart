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

class Fit { final Rect rect; final double ax, ay, crop; final bool cut; const Fit(this.rect, this.ax, this.ay, this.crop, this.cut); }

/// Added to the cost of a placement that cuts a face. A page has at most 4 photos and the flow compares cost / n plus bonuses below 0.2, so one cut face always loses to a candidate that cuts none.
const double kCutPenalty = 8.0;

/// Places a photo of aspect [a] into [slot]. The photo always fills the whole slot (cover); only the visible window moves.
/// The window is centred on the faces and clamped to the photo. [Fit.cut] is true when the faces do not fit inside it.
Fit fitBox(Rect slot, PhotoInfo info) {
  if (!(slot.width > 0) || !(slot.height > 0)) return Fit(slot, 0, 0, 0, false);
  final a = info.aspect.isFinite && info.aspect > 0 ? info.aspect : kUnknown.aspect, s = slot.width / slot.height;
  Rect? f = info.focus; if (f != null) { final m = 0.04; f = Rect.fromLTRB((f.left - m).clamp(0.0, 1.0), (f.top - m).clamp(0.0, 1.0), (f.right + m).clamp(0.0, 1.0), (f.bottom + m).clamp(0.0, 1.0)); }
  double vw = 1, vh = 1; if (a > s) { vw = s / a; } else { vh = a / s; }
  double ox = (1 - vw) / 2, oy = (1 - vh) / 2; bool cut = false;
  if (f != null) {
    if (vw < 1) { ox = (f.center.dx - vw / 2).clamp(0.0, 1 - vw); if (f.left < ox - 1e-6 || f.right > ox + vw + 1e-6) cut = true; }
    if (vh < 1) { oy = (f.center.dy - vh / 2).clamp(0.0, 1 - vh); if (f.top < oy - 1e-6 || f.bottom > oy + vh + 1e-6) cut = true; }
  }
  final ax = vw < 1 ? (ox / (1 - vw)) * 2 - 1 : 0.0, ay = vh < 1 ? (oy / (1 - vh)) * 2 - 1 : 0.0;
  return Fit(slot, ax, ay, 1 - vw * vh, cut);
}

/// Lower is better: cropped area, plus [kCutPenalty] when a face is cut.
double fitCost(Fit f) => f.crop + (f.cut ? kCutPenalty : 0);

void seedInfo(Uint8List b, double aspect) { _cache[b] = PhotoInfo(aspect, null); }
