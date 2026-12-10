import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'layouts_data.dart';
import 'layout_fit.dart';
import 'ui.dart';

class PageData { final PageLayout layout; final List<int> photos; final List<int> assign; PageData(this.layout, this.photos, [List<int>? assign]) : assign = assign ?? photos; }

List<PageLayout> poolFor(int fmt) => fmt == 0 ? kLayouts.where((l) => !l.landscape).toList() : kLayouts;

PageLayout? layoutById(String id) { for (final l in kLayouts) { if (l.id == id) return l; } return null; }

List<List<int>> _perms(int n) {
  if (n <= 1) return [[0]];
  final out = <List<int>>[]; final cur = List<int>.generate(n, (i) => i);
  void rec(int k) { if (k == n) { out.add(List.of(cur)); return; } for (int i = k; i < n; i++) { final t = cur[k]; cur[k] = cur[i]; cur[i] = t; rec(k + 1); final u = cur[k]; cur[k] = cur[i]; cur[i] = u; } }
  rec(0); return out;
}

/// Best assignment of the page's photos to the layout's photo slots (lowest crop and empty space). Returns (cost, photo index per photo slot).
(double, List<int>) _bestAssign(PageLayout l, List<int> idx, List<Uint8List?> photos, double pageAspect) {
  final w = 1000.0, h = 1000.0 / pageAspect; final slots = [for (final s in l.slots) if (s.photo) slotRect(s, w, h)];
  double best = 1e9; List<int> bp = idx;
  for (final pm in _perms(idx.length)) {
    double c = 0;
    for (int k = 0; k < slots.length && k < idx.length; k++) { c += fitCost(fitBox(slots[k], infoOf(photos[idx[pm[k]]]) ?? kUnknown)); }
    if (c < best - 1e-9) { best = c; bp = [for (final k in pm) idx[k]]; }
  }
  return (best, bp);
}

final Map<String, List<PageData>> _memo = {};

/// Places the photos on pages. A page uses ids[i] when the user chose a layout. Otherwise the layout is chosen from the photos' own orientation and faces, and photos swap slots to match each slot's shape.
List<PageData> flowPages(List<String> ids, int fmt, List<Uint8List?> photos, List<String> caps, double pageAspect) {
  final key = '$fmt|${ids.join(',')}|$pageAspect|${[for (int i = 0; i < photos.length; i++) '${identityHashCode(photos[i])}${infoOf(photos[i]) != null ? 1 : 0}${i < caps.length && caps[i].isNotEmpty ? 'c' : ''}'].join(',')}';
  final hit = _memo[key]; if (hit != null) return hit;
  final total = photos.length; final pool = poolFor(fmt); final out = <PageData>[]; int next = 0, i = 0; String prev = '';
  while (next < total) {
    final remaining = total - next;
    PageLayout? l = i < ids.length ? layoutById(ids[i]) : null; List<int>? asg;
    if (l != null) {
      final take = l.photos < remaining ? l.photos : remaining;
      final idx = [for (int k = 0; k < take; k++) next + k]; asg = _bestAssign(l, idx, photos, pageAspect).$2;
      out.add(PageData(l, idx, asg)); next += take; i++; prev = l.id; continue;
    }
    double bestScore = 1e9; PageLayout? bl; List<int>? ba; List<int> bidx = [];
    for (int n = 1; n <= 4 && n <= remaining; n++) {
      final idx = [for (int k = 0; k < n; k++) next + k];
      final hasCap = caps.length > next && caps[next].isNotEmpty;
      for (final c in pool) {
        if (c.photos != n) continue; if (c.caps > 0 && !hasCap) continue;
        final r = _bestAssign(c, idx, photos, pageAspect); double sc = r.$1 / n + (c.id == prev ? 0.15 : 0) + (n == 1 ? 0.03 : 0);
        if (sc < bestScore) { bestScore = sc; bl = c; ba = r.$2; bidx = idx; }
      }
    }
    bl ??= pool.firstWhere((x) => x.photos == 1); ba ??= [next]; if (bidx.isEmpty) bidx = [next];
    out.add(PageData(bl, bidx, ba)); next += bidx.length; i++; prev = bl.id;
  }
  if (_memo.length > 40) _memo.clear();
  return _memo[key] = out;
}

Rect slotRect(Slot s, double w, double h) {
  final m = w * 0.04, g = w * 0.012; final aw = w - 2 * m, ah = h - 2 * m;
  return Rect.fromLTWH(m + s.x / 100 * aw, m + s.y / 100 * ah, s.w / 100 * aw, s.h / 100 * ah).deflate(g / 2);
}

/// Preview of one book page with its layout.
class BookPageView extends StatelessWidget {
  final PageData page; final List<Uint8List?> photos; final List<String> caps; final double aspect;
  /// When set, every caption slot shows a pencil and a tap calls it with the photo index the caption belongs to and the caption's slot. Null: a plain page, as printed.
  final void Function(int photoIdx, Slot slot)? onEditCaption;
  const BookPageView({super.key, required this.page, required this.photos, required this.caps, required this.aspect, this.onEditCaption});
  @override
  Widget build(BuildContext context) => AspectRatio(aspectRatio: aspect, child: LayoutBuilder(builder: (c, bc) {
        final w = bc.maxWidth, h = bc.maxHeight; int pi = 0, ci = 0; final kids = <Widget>[];
        for (final s in page.layout.slots) {
          final r = slotRect(s, w, h);
          if (s.photo) {
            final idx = pi < page.assign.length ? page.assign[pi] : -1; pi++;
            final b = idx >= 0 && idx < photos.length ? photos[idx] : null;
            if (b != null) { final f = fitBox(r, infoOf(b) ?? kUnknown); kids.add(Positioned.fromRect(rect: f.rect, child: ClipRect(child: Image.memory(b, fit: BoxFit.cover, alignment: Alignment(f.ax, f.ay), width: f.rect.width, height: f.rect.height, gaplessPlayback: true)))); }
            else { kids.add(Positioned.fromRect(rect: r, child: const ColoredBox(color: Color(0xFFEEEEEE)))); }
          } else {
            final own = ci < page.assign.length; final idx = page.assign.isEmpty ? -1 : page.assign[own ? ci : page.assign.length - 1]; ci++;
            final t = idx >= 0 && idx < caps.length ? caps[idx] : ''; final edit = onEditCaption;
            // The text is painted by the PDF's own painter, so the lines break on screen exactly as in print. Pencil and placeholder exist only here.
            final Widget cap = t.isEmpty && edit != null && idx >= 0 ? Center(child: Text('הוסיפו כיתוב', textAlign: TextAlign.center, style: tx(w * 0.034, color: kMut))) : CustomPaint(size: r.size, painter: CaptionPainter(t, w * 0.034));
            kids.add(Positioned.fromRect(rect: r, child: edit == null || idx < 0 ? cap : Semantics(button: true, label: 'עריכת כיתוב', child: GestureDetector(key: own ? ValueKey('cap-edit-$idx') : null, behavior: HitTestBehavior.opaque, onTap: () => edit(idx, s), child: Stack(fit: StackFit.expand, children: [
              cap, PositionedDirectional(top: 0, start: 0, child: Icon(Icons.edit_rounded, size: (w * 0.05).clamp(12.0, 22.0), color: kMut)),
            ])))));
          }
        }
        return ColoredBox(color: Colors.white, child: Stack(children: kids));
      }));
}

/// Small schematic of a layout for the picker.
class LayoutThumb extends StatelessWidget {
  final PageLayout layout; final bool selected; final double aspect; final VoidCallback onTap;
  const LayoutThumb({super.key, required this.layout, required this.selected, required this.aspect, required this.onTap});
  @override
  Widget build(BuildContext context) => Pressable(onTap: onTap, child: Container(
      padding: const EdgeInsets.fromLTRB(7, 7, 7, 6),
      decoration: BoxDecoration(color: kPaper, border: Border.all(color: selected ? kInk : kInk.withValues(alpha: 0.12), width: selected ? 2.5 : 1.5), borderRadius: BorderRadius.circular(16)),
      child: Column(children: [
        Expanded(child: Center(child: AspectRatio(aspectRatio: aspect, child: ClipRRect(borderRadius: BorderRadius.circular(3), child: LayoutBuilder(builder: (c, bc) => Stack(children: [
          const Positioned.fill(child: ColoredBox(color: kCream)),
          for (final s in layout.slots) Positioned.fromRect(rect: slotRect(s, bc.maxWidth, bc.maxHeight), child: ColoredBox(color: s.photo ? (selected ? kSun : kSun2) : kInk.withValues(alpha: 0.14))),
        ])))))),
        const SizedBox(height: 6),
        Text(layout.name, style: tx(12, w: selected ? 700 : 600, color: selected ? kInk : kMut, h: 1.2), textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis),
      ])));
}

/// The one caption style, on screen and in the PDF: the bundled Heebo, so the lines break the same way in both and Hebrew never depends on the phone's own font.
TextStyle captionStyle(double fs) => tx(fs, w: 400, color: const Color(0xFF333333), h: 1.25);

/// True when [text] can be printed whole in caption [slot]: at most 4 lines and no taller than the slot, measured with the print caption's own metrics on a page 1000 wide.
bool captionFits(String text, Slot slot, double pageAspect) {
  if (text.isEmpty) return true;
  final r = slotRect(slot, 1000, 1000 / pageAspect);
  final tp = TextPainter(
    text: TextSpan(text: text, style: captionStyle(34)),
    textDirection: TextDirection.rtl, textAlign: TextAlign.center, maxLines: 4, ellipsis: '...',
  )..layout(minWidth: r.width, maxWidth: r.width);
  final ok = !tp.didExceedMaxLines && tp.height <= r.height + 0.5; tp.dispose(); return ok;
}

class CaptionPainter extends CustomPainter {
  final String text; final double fs; CaptionPainter(this.text, this.fs);
  @override
  void paint(Canvas canvas, Size size) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: captionStyle(fs)),
      textDirection: TextDirection.rtl, textAlign: TextAlign.center, maxLines: 4, ellipsis: '...',
    )..layout(minWidth: size.width, maxWidth: size.width);
    tp.paint(canvas, Offset(0, (size.height - tp.height) / 2 < 0 ? 0 : (size.height - tp.height) / 2));
  }
  @override
  bool shouldRepaint(covariant CustomPainter old) => true;
}
