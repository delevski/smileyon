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
  CoverColors(Color(0xFFFFB703), Color(0xFF222222), 'צהוב'),
  CoverColors(Color(0xFF7B2CBF), Color(0xFFFFFFFF), 'סגול'),
  CoverColors(Color(0xFFFFFFFF), Color(0xFF222222), 'לבן'),
];

class BookCfg {
  String title = 'הספר שלי'; String subtitle = ''; String spine = '';
  int color = 0; int fmt = 0; bool spineOn = true;
  CoverColors get cc => kCoverColors[color.clamp(0, kCoverColors.length - 1)];
  String get spineText => spine.isNotEmpty ? spine : title;
  double get aspect => fmt == 0 ? 210 / 297 : 1.0;
  Future<void> save() async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString('b_title', title); await sp.setString('b_sub', subtitle); await sp.setString('b_spine', spine);
    await sp.setInt('b_color', color); await sp.setInt('b_fmt', fmt); await sp.setBool('b_spineOn', spineOn);
  }
  Future<void> load() async {
    final sp = await SharedPreferences.getInstance();
    title = sp.getString('b_title') ?? title; subtitle = sp.getString('b_sub') ?? subtitle; spine = sp.getString('b_spine') ?? spine;
    color = sp.getInt('b_color') ?? color; fmt = sp.getInt('b_fmt') ?? fmt; spineOn = sp.getBool('b_spineOn') ?? spineOn;
  }
}

void _text(Canvas c, String t, double x, double y, double w, double size, Color col, {bool bold = false, int maxLines = 2}) {
  final tp = TextPainter(
    text: TextSpan(text: t, style: TextStyle(fontSize: size, color: col, fontWeight: bold ? FontWeight.bold : FontWeight.normal, height: 1.2)),
    textDirection: TextDirection.rtl, textAlign: TextAlign.center, maxLines: maxLines, ellipsis: '...',
  )..layout(minWidth: w, maxWidth: w);
  tp.paint(c, Offset(x, y));
}

class FrontPainter extends CustomPainter {
  final BookCfg cfg; FrontPainter(this.cfg);
  @override
  void paint(Canvas canvas, Size size) {
    final cc = cfg.cc; final w = size.width; final h = size.height;
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = cc.bg);
    canvas.drawCircle(Offset(w / 2, h * 0.24), w * 0.17, Paint()..color = cc.fg.withOpacity(0.15));
    _text(canvas, '😊', w * 0.1, h * 0.24 - w * 0.12, w * 0.8, w * 0.2, cc.fg, maxLines: 1);
    _text(canvas, cfg.title, w * 0.1, h * 0.44, w * 0.8, w * 0.10, cc.fg, bold: true, maxLines: 2);
    canvas.drawRect(Rect.fromLTWH(w * 0.35, h * 0.74, w * 0.3, math.max(1.0, w * 0.004)), Paint()..color = cc.fg.withOpacity(0.7));
    if (cfg.subtitle.isNotEmpty) _text(canvas, cfg.subtitle, w * 0.1, h * 0.78, w * 0.8, w * 0.045, cc.fg, maxLines: 2);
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
      text: TextSpan(text: cfg.spineText, style: TextStyle(fontSize: fs, color: cc.fg, fontWeight: FontWeight.bold)),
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
    canvas.drawRect(Rect.fromLTWH(0, 0, pageW, h), Paint()..color = cc.bg);
    _text(canvas, 'SmileyON 😊', pageW * 0.1, h * 0.9, pageW * 0.8, pageW * 0.035, cc.fg.withOpacity(0.7), maxLines: 1);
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

/// Builds the PDF (front cover, one photo per page, print cover spread as the last page), saves it and opens the share sheet.
Future<String> exportBookPdf(BookCfg cfg, List<Uint8List> photos) async {
  const mm = PdfPageFormat.mm;
  final double wPt = cfg.fmt == 0 ? 210 * mm : 210 * mm;
  final double hPt = cfg.fmt == 0 ? 297 * mm : 210 * mm;
  const int pxW = 1240; final int pxH = cfg.fmt == 0 ? 1754 : 1240;
  final doc = pw.Document(title: cfg.title, author: 'SmileyON');
  final front = await renderPng(FrontPainter(cfg), pxW, pxH);
  final frontImg = pw.MemoryImage(front);
  doc.addPage(pw.Page(pageFormat: PdfPageFormat(wPt, hPt), margin: pw.EdgeInsets.zero,
      build: (c) => pw.SizedBox(width: wPt, height: hPt, child: pw.Image(frontImg, fit: pw.BoxFit.fill))));
  int skipped = 0; int n = 0;
  for (final b in photos) {
    pw.MemoryImage im;
    try { im = pw.MemoryImage(b); } catch (_) { skipped++; continue; }
    n++; final pageNo = n;
    doc.addPage(pw.Page(pageFormat: PdfPageFormat(wPt, hPt), margin: pw.EdgeInsets.all(8 * mm),
        build: (c) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
              pw.Expanded(child: pw.Center(child: pw.Image(im, fit: pw.BoxFit.contain))),
              pw.SizedBox(height: 6),
              pw.Text("$pageNo", style: const pw.TextStyle(fontSize: 9)),
            ])));
  }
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
  return 'ה-PDF מוכן ($mb MB): כריכה, $n עמודים, ודף כריכה פרוסה להדפסה (שדרה כ-${spineMm.toStringAsFixed(1)} מ"מ)${skipped > 0 ? '. $skipped תמונות בפורמט לא נתמך דולגו' : ''}';
}
