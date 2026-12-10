import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'pages.dart';
import 'layout_fit.dart';

class CoverColors {
  final Color bg, fg; final String name;
  const CoverColors(this.bg, this.fg, this.name);
}

const List<CoverColors> kCoverColors = [
  CoverColors(Color(0xFFFF5D8F), Color(0xFFFFFFFF), 'ורוד'),
  CoverColors(Color(0xFF1F3A5F), Color(0xFFFFFFFF), 'כחול כהה'),
  CoverColors(Color(0xFF2E7D5B), Color(0xFFFFFFFF), 'ירוק'),
  CoverColors(Color(0xFFF4E9D8), Color(0xFF3B2F2F), 'קרם'),
  CoverColors(Color(0xFF111111), Color(0xFFFFD166), 'שחור וזהב'),
  CoverColors(Color(0xFFFFD21F), Color(0xFF1B1915), 'צהוב'),
  CoverColors(Color(0xFF7B2CBF), Color(0xFFFFFFFF), 'סגול'),
  CoverColors(Color(0xFFFFFFFF), Color(0xFF222222), 'לבן'),
];

class BookCfg {
  String title = 'הספר שלי'; String subtitle = ''; String spine = '';
  int color = 5; int fmt = 0; bool spineOn = true; int style = 1; List<String> pageLayouts = [];
  /// Captions the customer wrote, by uploaded object name. They win over the agent's caption; an empty text means no caption. Kept on the device only.
  Map<String, String> caps = {};
  CoverColors get cc => kCoverColors[color.clamp(0, kCoverColors.length - 1)];
  String get spineText => spine.isNotEmpty ? spine : title;
  double get aspect => fmt == 0 ? 210 / 297 : 1.0;
  Future<void> save() async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString('b_title', title); await sp.setString('b_sub', subtitle); await sp.setString('b_spine', spine);
    await sp.setInt('b_color', color); await sp.setInt('b_fmt', fmt); await sp.setBool('b_spineOn', spineOn); await sp.setInt('b_style', style); await sp.setStringList('b_layouts', pageLayouts); await sp.setString('b_caps', jsonEncode(caps));
  }
  Future<void> load() async {
    final sp = await SharedPreferences.getInstance();
    title = sp.getString('b_title') ?? title; subtitle = sp.getString('b_sub') ?? subtitle; spine = sp.getString('b_spine') ?? spine;
    color = sp.getInt('b_color') ?? color; fmt = sp.getInt('b_fmt') ?? fmt; spineOn = sp.getBool('b_spineOn') ?? spineOn; style = sp.getInt('b_style') ?? style; pageLayouts = sp.getStringList('b_layouts') ?? pageLayouts;
    try { final j = jsonDecode(sp.getString('b_caps') ?? '{}'); caps = {if (j is Map) for (final e in j.entries) if (e.key is String && e.value is String) e.key as String: e.value as String}; } catch (_) { caps = {}; }
  }
}


const List<String> kCoverStyles = ['חלק', 'קרניים', 'גלים', 'נקודות', 'מסגרת', 'קונפטי', 'פסים', 'שמש וגבעות'];

/// Designed cover backgrounds drawn on the device (no network, no cost).
void paintCoverBg(Canvas c, Size s, CoverColors cc, int style) {
  final w = s.width, h = s.height; final bg = cc.bg, fg = cc.fg;
  final dark = Color.lerp(bg, Colors.black, 0.16)!, light = Color.lerp(bg, Colors.white, 0.28)!;
  c.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = bg);
  c.save(); c.clipRect(Rect.fromLTWH(0, 0, w, h));
  switch (style) {
    case 1: {
      final o = Offset(w / 2, h * 0.24); const n = 18; final r = math.sqrt(w * w + h * h);
      for (int i = 0; i < n; i += 2) {
        final a0 = 2 * math.pi * i / n, a1 = 2 * math.pi * (i + 1) / n;
        final pth = Path()..moveTo(o.dx, o.dy)..lineTo(o.dx + r * math.cos(a0), o.dy + r * math.sin(a0))..lineTo(o.dx + r * math.cos(a1), o.dy + r * math.sin(a1))..close();
        c.drawPath(pth, Paint()..color = light.withOpacity(0.55));
      }
      break; }
    case 2: {
      for (int k = 0; k < 4; k++) {
        final base = h * (0.62 + k * 0.1); final amp = h * 0.018; final path = Path()..moveTo(0, h);
        for (double x = 0; x <= w; x += w / 40) { path.lineTo(x, base + amp * math.sin((x / w) * 2 * math.pi * 2 + k)); }
        path.lineTo(w, h); path.close();
        c.drawPath(path, Paint()..color = Color.lerp(bg, Colors.black, 0.08 + 0.07 * k)!);
      }
      break; }
    case 3: {
      final step = w / 9;
      for (int i = 0; i < 12; i++) { for (int j = 0; j < 16; j++) {
        final x = i * step + ((j % 2) * step / 2), y = j * step; c.drawCircle(Offset(x, y), step * 0.18, Paint()..color = fg.withOpacity(0.14));
      } }
      break; }
    case 4: {
      final m = w * 0.05; final st = Paint()..style = PaintingStyle.stroke..color = fg.withOpacity(0.8)..strokeWidth = math.max(1.5, w * 0.006);
      c.drawRect(Rect.fromLTWH(m, m, w - 2 * m, h - 2 * m), st); c.drawRect(Rect.fromLTWH(m * 1.6, m * 1.6, w - 3.2 * m, h - 3.2 * m), st..strokeWidth = math.max(0.8, w * 0.003));
      for (final p in [Offset(m, m), Offset(w - m, m), Offset(m, h - m), Offset(w - m, h - m)]) { c.drawCircle(p, w * 0.018, Paint()..color = fg.withOpacity(0.9)); }
      break; }
    case 5: {
      final rnd = math.Random(11); final cols = [fg.withOpacity(0.35), light, dark, Color.lerp(bg, fg, 0.5)!.withOpacity(0.6)];
      for (int i = 0; i < 70; i++) {
        final p = Offset(rnd.nextDouble() * w, rnd.nextDouble() * h); final sz = w * (0.012 + rnd.nextDouble() * 0.03); final col = Paint()..color = cols[i % cols.length];
        if (i % 3 == 0) { c.save(); c.translate(p.dx, p.dy); c.rotate(rnd.nextDouble() * math.pi); c.drawRect(Rect.fromCenter(center: Offset.zero, width: sz * 2, height: sz), col); c.restore(); } else { c.drawCircle(p, sz, col); }
      }
      break; }
    case 6: {
      final sw = w * 0.09;
      for (double x = -h; x < w + h; x += sw * 2) {
        final path = Path()..moveTo(x, h)..lineTo(x + sw, h)..lineTo(x + sw + h, 0)..lineTo(x + h, 0)..close(); c.drawPath(path, Paint()..color = light.withOpacity(0.35));
      }
      break; }
    case 7: {
      c.drawCircle(Offset(w * 0.5, h * 0.2), w * 0.2, Paint()..color = const Color(0xFFFFD166).withOpacity(0.95));
      for (int k = 0; k < 2; k++) {
        final path = Path()..moveTo(0, h);
        for (double x = 0; x <= w; x += w / 30) { path.lineTo(x, h * (0.80 - 0.07 * k) - h * 0.05 * math.sin(x / w * math.pi * (1.5 + k) + k * 2)); }
        path.lineTo(w, h); path.close(); c.drawPath(path, Paint()..color = k == 0 ? dark : Color.lerp(bg, Colors.black, 0.3)!);
      }
      break; }
    default: break;
  }
  c.restore();
}

void _text(Canvas c, String t, double x, double y, double w, double size, Color col, {bool bold = false, int maxLines = 2, bool fredoka = false}) {
  final tp = TextPainter(
    text: TextSpan(text: t, style: TextStyle(fontSize: size, color: col, fontWeight: bold ? FontWeight.bold : FontWeight.normal, height: 1.2, fontFamily: fredoka ? 'Fredoka' : null, fontFamilyFallback: fredoka ? const ['Heebo'] : null, fontVariations: fredoka ? [ui.FontVariation('wght', bold ? 600 : 500)] : null)),
    textDirection: TextDirection.rtl, textAlign: TextAlign.center, maxLines: maxLines, ellipsis: '...',
  )..layout(minWidth: w, maxWidth: w);
  tp.paint(c, Offset(x, y));
}

class FrontPainter extends CustomPainter {
  final BookCfg cfg; FrontPainter(this.cfg);
  @override
  void paint(Canvas canvas, Size size) {
    final cc = cfg.cc; final w = size.width; final h = size.height;
    paintCoverBg(canvas, size, cc, cfg.style);
    canvas.drawCircle(Offset(w / 2, h * 0.24), w * 0.17, Paint()..color = cc.fg.withOpacity(0.15));
    _text(canvas, cfg.title, w * 0.1, h * 0.44, w * 0.8, w * 0.10, cc.fg, bold: true, maxLines: 2, fredoka: true);
    canvas.drawRect(Rect.fromLTWH(w * 0.35, h * 0.74, w * 0.3, math.max(1.0, w * 0.004)), Paint()..color = cc.fg.withOpacity(0.7));
    if (cfg.subtitle.isNotEmpty) _text(canvas, cfg.subtitle, w * 0.1, h * 0.78, w * 0.8, w * 0.045, cc.fg, maxLines: 2, fredoka: true);
  }
  @override
  bool shouldRepaint(covariant CustomPainter old) => true;
}

class SpinePainter extends CustomPainter {
  final BookCfg cfg; SpinePainter(this.cfg);
  @override
  void paint(Canvas canvas, Size size) {
    final cc = cfg.cc;
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), Paint()..color = Color.lerp(cc.bg, Colors.black, 0.12)!);
    if (!cfg.spineOn) return;
    final fs = math.max(6.0, size.width * 0.55); final len = size.height * 0.8;
    final tp = TextPainter(
      text: TextSpan(text: cfg.spineText, style: TextStyle(fontSize: fs, color: cc.fg, fontWeight: FontWeight.bold, fontFamily: 'Fredoka', fontFamilyFallback: const ['Heebo'], fontVariations: [ui.FontVariation('wght', 600)])),
      textDirection: TextDirection.rtl, textAlign: TextAlign.center, maxLines: 1, ellipsis: '...',
    )..layout(minWidth: 0, maxWidth: len);
    canvas.save(); canvas.translate(size.width / 2, size.height / 2); canvas.rotate(math.pi / 2);
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2)); canvas.restore();
  }
  @override
  bool shouldRepaint(covariant CustomPainter old) => true;
}

/// Flat cover for print: back | spine | front. Hebrew book: front on the right, spine in the middle, back on the left.
class SpreadPainter extends CustomPainter {
  final BookCfg cfg; final double pageW; final double spineW;
  SpreadPainter(this.cfg, this.pageW, this.spineW);
  @override
  void paint(Canvas canvas, Size size) {
    final cc = cfg.cc; final h = size.height;
    paintCoverBg(canvas, Size(pageW, h), cc, cfg.style);
    _text(canvas, 'SmileyON', pageW * 0.1, h * 0.9, pageW * 0.8, pageW * 0.035, cc.fg.withOpacity(0.7), maxLines: 1);
    canvas.save(); canvas.translate(pageW, 0); SpinePainter(cfg).paint(canvas, Size(spineW, h)); canvas.restore();
    canvas.save(); canvas.translate(pageW + spineW, 0); FrontPainter(cfg).paint(canvas, Size(pageW, h)); canvas.restore();
  }
  @override
  bool shouldRepaint(covariant CustomPainter old) => true;
}

Future<Uint8List> renderPng(CustomPainter p, int w, int h) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec, Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()));
  p.paint(c, Size(w.toDouble(), h.toDouble()));
  final img = await rec.endRecording().toImage(w, h);
  final bd = await img.toByteData(format: ui.ImageByteFormat.png);
  return bd!.buffer.asUint8List();
}

/// The crop window of [f] as the pdf package's alignment. Its y axis points up (+1 is the top), Flutter's points down, so y is flipped: the PDF shows the same part of the photo as the screen.
pw.Alignment pdfAlign(Fit f) => pw.Alignment(f.ax, -f.ay);

/// Builds the PDF (front cover, pages laid out with the chosen page layouts, print cover spread as the last page), saves it and opens the share sheet.
Future<String> exportBookPdf(BookCfg cfg, List<Uint8List> photos, List<String> captions) async {
  const mm = PdfPageFormat.mm;
  final double wPt = 210 * mm;
  final double hPt = cfg.fmt == 0 ? 297 * mm : 210 * mm;
  const int pxW = 1240; final int pxH = cfg.fmt == 0 ? 1754 : 1240;
  final doc = pw.Document(title: cfg.title, author: 'SmileyON');
  final front = await renderPng(FrontPainter(cfg), pxW, pxH);
  final frontImg = pw.MemoryImage(front);
  doc.addPage(pw.Page(pageFormat: PdfPageFormat(wPt, hPt), margin: pw.EdgeInsets.zero,
      build: (c) => pw.SizedBox(width: wPt, height: hPt, child: pw.Image(frontImg, fit: pw.BoxFit.fill))));
  int skipped = 0;
  final imgs = <pw.MemoryImage?>[];
  for (final b in photos) { try { imgs.add(pw.MemoryImage(b)); } catch (_) { imgs.add(null); skipped++; } }
  await prepInfos(photos); final flow = flowPages(cfg.pageLayouts, cfg.fmt, photos, captions, wPt / hPt);
  for (final pd in flow) {
    final kids = <pw.Widget>[]; int pi = 0, ci = 0;
    for (final s in pd.layout.slots) {
      final r = slotRect(s, wPt, hPt);
      if (s.photo) {
        final idx = pi < pd.assign.length ? pd.assign[pi] : -1; pi++;
        final im = idx >= 0 ? imgs[idx] : null;
        if (im != null) { final f = fitBox(r, infoOf(photos[idx]) ?? kUnknown); kids.add(pw.Positioned(left: f.rect.left, top: f.rect.top, child: pw.SizedBox(width: f.rect.width, height: f.rect.height, child: pw.ClipRect(child: pw.Image(im, fit: pw.BoxFit.cover, alignment: pdfAlign(f)))))); }
      } else {
        final idx = pd.assign.isEmpty ? -1 : pd.assign[ci < pd.assign.length ? ci : pd.assign.length - 1]; ci++;
        final t = idx >= 0 && idx < captions.length ? captions[idx] : '';
        if (t.isNotEmpty) {
          const sc = 3.0;
          final png = await renderPng(CaptionPainter(t, wPt * 0.034 * sc), (r.width * sc).round(), (r.height * sc).round());
          kids.add(pw.Positioned(left: r.left, top: r.top, child: pw.SizedBox(width: r.width, height: r.height, child: pw.Image(pw.MemoryImage(png), fit: pw.BoxFit.contain))));
        }
      }
    }
    doc.addPage(pw.Page(pageFormat: PdfPageFormat(wPt, hPt), margin: pw.EdgeInsets.zero, build: (c) => pw.SizedBox(width: wPt, height: hPt, child: pw.Stack(children: kids))));
  }
  final n = flow.length;
  final spineMm = math.max(3.0, n * 0.12);
  final spinePt = spineMm * mm; final spinePx = (spinePt * pxW / wPt).round();
  final spreadPng = await renderPng(SpreadPainter(cfg, pxW.toDouble(), spinePx.toDouble()), 2 * pxW + spinePx, pxH);
  final spreadImg = pw.MemoryImage(spreadPng); final sw = 2 * wPt + spinePt;
  doc.addPage(pw.Page(pageFormat: PdfPageFormat(sw, hPt), margin: pw.EdgeInsets.zero,
      build: (c) => pw.SizedBox(width: sw, height: hPt, child: pw.Image(spreadImg, fit: pw.BoxFit.fill))));
  final bytes = await doc.save();
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}/smileyon-book.pdf'); await f.writeAsBytes(bytes);
  await Share.shareXFiles([XFile(f.path, mimeType: 'application/pdf')], text: cfg.title);
  final mb = (bytes.length / 1048576).toStringAsFixed(1);
  return 'ה-PDF מוכן ($mb MB): כריכה, $n עמודי סידור (${photos.length} תמונות), ודף כריכה פרוסה להדפסה (שדרה כ-${spineMm.toStringAsFixed(1)} מ"מ)${skipped > 0 ? '. $skipped תמונות בפורמט לא נתמך דולגו' : ''}';
}
