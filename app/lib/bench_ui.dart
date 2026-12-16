// Dev-only screens of the scan-speed benchmark ([Bench]): the run screen and the face-marking screen. main.dart opens them only when [Bench.enabled]
// (const !kReleaseMode), so a release build drops them. All text is Hebrew; run names and numbers are the only Latin text.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';
import 'analyzer.dart';
import 'bench.dart';
import 'ui.dart';

/// The 192px crop of the face with normalised [box] in the photo with asset id [id] (null when it cannot be read).
typedef BenchCrop = Future<Uint8List?> Function(String id, List<double> box);
/// A small thumbnail of the whole photo and its width / height ratio (null when it cannot be read).
typedef BenchPhoto = Future<({Uint8List bytes, double ratio})?> Function(String id);

/// Production crop: [Analyzer.cropFace] on the gallery asset.
Future<Uint8List?> benchCrop(String id, List<double> box) async { final a = await AssetEntity.fromId(id); return a == null ? null : Analyzer.cropFace(a, box); }
/// Production whole photo: a 640px gallery thumbnail, ratio from the asset's oriented size.
Future<({Uint8List bytes, double ratio})?> benchPhoto(String id) async {
  final a = await AssetEntity.fromId(id); if (a == null) return null; final d = await Analyzer.thumb(a, 640); if (d == null) return null;
  final w = a.orientatedWidth, h = a.orientatedHeight; return (bytes: d, ratio: w > 0 && h > 0 ? w / h : 4 / 3);
}

/// Screen title row: a back arrow (goes through the route's PopScope) and the title.
Widget _head(BuildContext c, String t) => Row(children: [
      IconButton(onPressed: () => Navigator.of(c).maybePop(), icon: const Icon(Icons.arrow_forward_rounded)),
      const SizedBox(width: 4), Expanded(child: Text(t, style: dx(26, h: 1.15))),
    ]);

Widget _page(List<Widget> children) => Scaffold(backgroundColor: kCream, body: Surface(dark: false, child: SafeArea(child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: children))));

/// The people load as the benchmark screen sees it: [on] notifies when it changes, [done] = the load has ended (either way), [ok] = the face model loaded.
class BenchPeople { const BenchPeople(this.on, this.done, this.ok); final Listenable on; final bool Function() done, ok; }
const String kBenchWaitPeople = 'ממתינים לטעינת זיהוי האנשים';
const String kBenchNoPeople = 'זיהוי האנשים לא זמין: מדדי האנשים לא יימדדו';

class BenchScreen extends StatelessWidget {
  /// [people]: null counts as loaded and available (widget tests).
  const BenchScreen({super.key, required this.bench, this.people, this.crop = benchCrop, this.photo = benchPhoto});
  final Bench bench; final BenchPeople? people; final BenchCrop crop; final BenchPhoto photo;
  @override
  Widget build(BuildContext context) => _BenchBody(bench: bench, people: people, crop: crop, photo: photo);
}

class _BenchBody extends StatefulWidget {
  const _BenchBody({required this.bench, required this.people, required this.crop, required this.photo});
  final Bench bench; final BenchPeople? people; final BenchCrop crop; final BenchPhoto photo;
  @override State<_BenchBody> createState() => _BenchBodyState();
}
class _BenchBodyState extends State<_BenchBody> {
  // The finished runs and phase-1 state are file checks: during a run they are read once per run (when runPos or runName changes), not on every photo.
  String? _at; List<String> _fin = const []; bool _p1 = false;
  @override void initState() { super.initState(); final b = widget.bench; if (b.sample == null && !b.running) WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted && b.sample == null && !b.running) b.prepare(); }); }

  void _askStop(BuildContext context) => showDialog<void>(context: context, builder: (c) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(title: Text('לעצור את המדידה?', style: dx(22, color: kInk, h: 1.25)),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text('המשיכו', style: dx(16, color: kInk))), TextButton(onPressed: () { Navigator.pop(c); widget.bench.stop(); Navigator.of(context).pop(); }, child: Text('עצרו', style: dx(16, color: kBad)))])));

  void _askNew(BuildContext context) => showDialog<void>(context: context, builder: (c) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(title: Text('להחליף את המדגם? ההרצות הקיימות יישמרו בצד ולא ייכללו בייצוא', style: dx(22, color: kInk, h: 1.25)),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text('ביטול', style: dx(16, color: kInk))), TextButton(onPressed: () { Navigator.pop(c); widget.bench.newSample(); }, child: Text('החליפו', style: dx(16, color: kBad)))])));

  @override
  Widget build(BuildContext context) { final pp = widget.people; return ListenableBuilder(listenable: Listenable.merge([widget.bench, if (pp != null) pp.on]), builder: (c, _) {
        final b = widget.bench, s = b.sample, run = b.running, mut = kInk.withValues(alpha: 0.62);
        final at = run ? '${b.runPos}|${b.runName}' : null; if (at == null || at != _at) { _fin = b.finished; _p1 = b.phase1Done; } _at = at;
        final pDone = pp == null || pp.done(), pOk = pp == null || pp.ok();
        final p2Why = b.bestPx == null ? kBenchNoBest : (!_p1 ? kBenchNeedP1 : null);
        final rep = b.replacing, idle = s != null && !run && !rep, go = idle && pDone, nDisp = idle ? b.disputes().length : null; // not counted during a run: the comparison would cost time inside the measurement
        Widget line(String t, {Key? key, Color? color}) => Padding(padding: const EdgeInsets.only(top: 8), child: Text(t, key: key, style: tx(14, h: 1.4, color: color)));
        return PopScope(canPop: !run, onPopInvokedWithResult: (did, _) { if (!did && b.running) _askStop(c); }, child: _page([
          _head(c, 'מדידת מהירות הסריקה'),
          line(s != null ? (b.sampleMin != null ? 'מדגם: ${s.length} תמונות גדולות (צד קצר מ-${b.sampleMin} פיקסלים)' : 'המדגם: ${s.length} תמונות') : (b.msg.isNotEmpty ? b.msg : 'מכין את המדגם...'), key: const ValueKey('bench-sample')),
          if (s != null && b.msg.isNotEmpty) line(b.msg, key: const ValueKey('bench-msg'), color: kInk),
          if (b.otherSample && b.msg != kBenchForeign) line(kBenchForeign, key: const ValueKey('bench-foreign'), color: kInk),
          if (!pDone) line(kBenchWaitPeople, key: const ValueKey('bench-people'), color: mut) else if (!pOk) line(kBenchNoPeople, key: const ValueKey('bench-people'), color: mut),
          if (rep) line(kBenchReplacing, key: const ValueKey('bench-replacing'), color: kInk),
          if (run) Panel(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('הרצה ${b.runPos} מתוך ${b.runCnt} · ${b.runName ?? ''}', style: tx(15, w: 700)),
            const SizedBox(height: 8), LinearProgressIndicator(value: b.total <= 0 ? 0 : b.done / b.total, minHeight: 6, borderRadius: BorderRadius.circular(99)),
            const SizedBox(height: 8), Text('נותחו ${b.done} מתוך ${b.total}', style: tx(14)),
            if (b.cooling) Padding(padding: const EdgeInsets.only(top: 4), child: Text('ממתינים להתקררות (${b.coolSec ~/ 60}:${(b.coolSec % 60).toString().padLeft(2, '0')})', style: tx(14, color: mut))),
          ])),
          const SizedBox(height: 16),
          BrandButton('הריצו את שלב 1', key: const ValueKey('bench-p1'), icon: Icons.play_arrow_rounded, onTap: go ? () => b.runQueue(1) : null),
          const SizedBox(height: 10),
          BrandButton('הריצו את שלב 2', key: const ValueKey('bench-p2'), icon: Icons.play_arrow_rounded, onTap: go && p2Why == null ? () => b.runQueue(2) : null),
          if (p2Why != null) line(p2Why, color: mut),
          const SizedBox(height: 10),
          BrandButton('הריצו את שלב 3 (אימות)', key: const ValueKey('bench-p3'), icon: Icons.play_arrow_rounded, onTap: go ? () => b.runQueue(3) : null),
          const SizedBox(height: 10),
          BrandButton('מדגם חדש: תמונות גדולות', key: const ValueKey('bench-newsample'), ghost: true, icon: Icons.photo_library_rounded, onTap: idle ? () => _askNew(c) : null),
          const SizedBox(height: 10),
          BrandButton(b.stopping ? 'עוצרים...' : 'עצרו', key: const ValueKey('bench-stop'), ghost: true, icon: Icons.stop_rounded, onTap: run && !b.stopping ? b.stop : null),
          const SizedBox(height: 18),
          Text('הגודל הטוב ביותר', style: tx(14, w: 700)), const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [for (final px in kBenchSizes) Pill('$px', key: ValueKey('bench-best-$px'), selected: b.bestPx == px, onTap: () { if (idle) b.setBest(px); })]),
          const SizedBox(height: 18),
          BrandButton(nDisp == null ? 'סימון פנים' : 'סימון פנים ($nDisp)', key: const ValueKey('bench-mark'), ghost: true, icon: Icons.face_rounded,
              onTap: idle ? () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => MarkScreen(bench: b, crop: widget.crop, photo: widget.photo))) : null),
          const SizedBox(height: 10),
          BrandButton('ייצוא התוצאות', key: const ValueKey('bench-export'), ghost: true, icon: Icons.ios_share_rounded, onTap: idle ? b.writeExport : null),
          const SizedBox(height: 18),
          _Runs(bench: b, names: _fin),
        ]));
      }); }
}

/// One line per finished run [names], read from its file under priv/bench: name, total minutes, seconds per photo ('לא נקרא' when the file cannot be read).
Future<List<String>> benchRunRows(Bench b, List<String> names) async {
  Future<String> row(String n) async {
    try {
      final j = jsonDecode(await File('${b.priv.path}/bench/$n.json').readAsString()) as Map; final ms = (j['wallMs'] as num).toInt(), k = (j['photos'] as List).length;
      return '$n · ${(ms / 60000).toStringAsFixed(1)} דקות · ${k == 0 ? '-' : (ms / 1000 / k).toStringAsFixed(1)} שניות לתמונה';
    } catch (_) { return '$n · לא נקרא'; }
  }
  return [for (final n in names) await row(n)];
}

/// The finished runs, read from their files (wall time and photo count): name, total minutes, seconds per photo. Read again when the list of names changes.
class _Runs extends StatefulWidget { const _Runs({required this.bench, required this.names}); final Bench bench; final List<String> names; @override State<_Runs> createState() => _RunsState(); }
class _RunsState extends State<_Runs> {
  String _key = ''; Future<List<String>>? _rows;
  @override
  Widget build(BuildContext context) {
    if (widget.names.isEmpty) return Text('אין עדיין הרצות שהסתיימו', style: tx(14, color: kInk.withValues(alpha: 0.62)));
    final k = widget.names.join('|'); if (k != _key || _rows == null) { _key = k; _rows = benchRunRows(widget.bench, widget.names); }
    return FutureBuilder<List<String>>(future: _rows, builder: (c, snap) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('הרצות שהסתיימו', style: tx(14, w: 700)), const SizedBox(height: 6),
          for (final r in snap.data ?? [for (final n in widget.names) '$n · ...']) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(r, style: tx(14))),
        ]));
  }
}

class MarkScreen extends StatelessWidget {
  const MarkScreen({super.key, required this.bench, this.crop = benchCrop, this.photo = benchPhoto});
  final Bench bench; final BenchCrop crop; final BenchPhoto photo;
  @override
  Widget build(BuildContext context) => _MarkBody(bench: bench, crop: crop, photo: photo);
}

class _MarkBody extends StatefulWidget { const _MarkBody({required this.bench, required this.crop, required this.photo}); final Bench bench; final BenchCrop crop; final BenchPhoto photo; @override State<_MarkBody> createState() => _MarkBodyState(); }
class _MarkBodyState extends State<_MarkBody> {
  bool _busy = false;
  /// The current face (asset id and box), its crop once loaded, whether that load ended, and whether the crop cannot be shown (null, a throw, or bytes that do not decode).
  String _for = ''; Uint8List? _cropB; bool _cropDone = false, _cropBad = false; Future<({Uint8List bytes, double ratio})?>? _photo;
  void _load(String k, String id, List<double> box) {
    _for = k; _cropB = null; _cropDone = false; _cropBad = false; _photo = widget.photo(id);
    widget.crop(id, box).then<Uint8List?>((v) => v, onError: (_) => null).then((v) { if (!mounted || _for != k) return; setState(() { _cropB = v; _cropDone = true; _cropBad = v == null; }); });
  }
  void _broken(String k) => WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted && _for == k && !_cropBad) setState(() => _cropBad = true); });
  Future<void> _do(Future<void> Function() f) async { if (_busy) return; setState(() => _busy = true); try { await f(); } finally { if (mounted) setState(() => _busy = false); } }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: widget.bench, builder: (c, _) {
        final b = widget.bench, d = b.disputes(), s = b.sample, given = b.answered;
        final cur = d.isEmpty || s == null ? null : d.first, id = cur == null ? null : s![cur.photo];
        if (cur != null) { final k = '$id ${cur.box.join(',')}'; if (k != _for) _load(k, id!, cur.box); }
        final k = _for, blind = _cropBad, wait = !_cropDone; // face / not a face only once the crop has loaded
        Widget ans(String label, String key, String v, {bool ghost = false}) => Expanded(child: BrandButton(label, key: ValueKey(key), ghost: ghost, onTap: _busy || ((blind || wait) && v != 'u') ? null : () => _do(() => b.mark(cur!.photo, cur.box, v))));
        final undo = TextButton(key: const ValueKey('mark-undo'), onPressed: _busy ? null : () => _do(b.unmarkLast), child: Text('בטלו את האחרון', style: tx(14, w: 700)));
        return _page([
          _head(c, 'סימון פנים'),
          if (cur == null) ...[const SizedBox(height: 40), Center(child: Text('אין עוד פנים לסימון', style: dx(20))), const SizedBox(height: 12), Center(child: undo)]
          else ...[
            Padding(padding: const EdgeInsets.only(top: 4, bottom: 12), child: Text('${given + 1} מתוך ${given + d.length}', key: const ValueKey('mark-count'), style: tx(14, color: kInk.withValues(alpha: 0.62)))),
            Center(child: ClipRRect(borderRadius: BorderRadius.circular(16), child: SizedBox(width: 192, height: 192, child: _cropB == null || blind
                ? ColoredBox(color: kInk.withValues(alpha: 0.08), child: _cropDone ? const Icon(Icons.image_not_supported_rounded) : null)
                : Image.memory(_cropB!, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) { _broken(k); return ColoredBox(color: kInk.withValues(alpha: 0.08)); })))),
            if (blind) Padding(padding: const EdgeInsets.only(top: 8), child: Center(child: Text('לא ניתן לטעון את התמונה', key: const ValueKey('mark-bad'), style: tx(14, w: 700, color: kBad)))),
            const SizedBox(height: 14),
            Center(child: SizedBox(width: 200, child: FutureBuilder<({Uint8List bytes, double ratio})?>(future: _photo, builder: (_, sn) { final p = sn.data; if (p == null) return const SizedBox(height: 40);
              return AspectRatio(aspectRatio: p.ratio, child: Stack(fit: StackFit.expand, children: [Image.memory(p.bytes, fit: BoxFit.fill, gaplessPlayback: true), CustomPaint(painter: _BoxPaint(cur.box))])); }))),
            const SizedBox(height: 18),
            Row(children: [ans('פנים', 'mark-f', 'f'), const SizedBox(width: 8), ans('לא פנים', 'mark-n', 'n'), const SizedBox(width: 8), ans('לא בטוח', 'mark-u', 'u', ghost: true)]),
            const SizedBox(height: 8), Center(child: undo),
          ],
        ]);
      });
}

/// The face's normalised box drawn over the whole photo.
class _BoxPaint extends CustomPainter {
  _BoxPaint(this.b); final List<double> b;
  @override void paint(Canvas c, Size s) => c.drawRect(Rect.fromLTRB(b[0] * s.width, b[1] * s.height, b[2] * s.width, b[3] * s.height), Paint()..style = PaintingStyle.stroke..strokeWidth = 2..color = kSun);
  @override bool shouldRepaint(_BoxPaint o) => o.b != b;
}
