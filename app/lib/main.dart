import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'analyzer.dart';
import 'api.dart';
import 'book.dart';
import 'pages.dart';
import 'layouts_data.dart';
import 'prompt.dart';
import 'ui.dart';
import 'layout_fit.dart';

void main() => runApp(const SmileyApp());

enum Stage { login, years, scanning, faces, ranking, results }

class Pick { final Shot s; final RankRow r; final Uint8List thumb; final double score; Pick(this.s, this.r, this.thumb, this.score); String? obj; }

class AppState extends ChangeNotifier {
  Stage stage = Stage.login; String? token; String msg = ''; double prog = 0;
  List<Shot> all = []; Map<int, int> yearCounts = {}; final Set<int> chosenYears = {};
  List<Shot> analyzed = []; List<Shot> faceOptions = []; Uint8List? target;
  final Map<int, List<Pick>> results = {}; String upMsg = ''; bool busy = false; int upOk = 0; int? fYear; int facesSeen = 0; bool usePerson = true; int tab = 0; List<String> album = []; final Map<String, Uint8List> imgs = {}; final Set<String> cart = {}; bool albumBusy = false; String albumMsg = '';

  Future<void> init() async {
    final sp = await SharedPreferences.getInstance(); token = sp.getString('token'); picksPerYear = sp.getInt('picksPerYear') ?? 10; await book.load();
    final links = AppLinks(); final first = await links.getInitialLink(); if (first != null) await _onLink(first);
    links.uriLinkStream.listen(_onLink);
    if (token != null) { stage = Stage.years; await loadYears(); }
    notifyListeners();
  }
  Future<void> _onLink(Uri u) async {
    if (u.scheme == 'smileyon' && u.host == 'auth') { final t = u.queryParameters['t']; if (t != null && t.isNotEmpty) { token = t; (await SharedPreferences.getInstance()).setString('token', t); stage = Stage.years; await loadYears(); notifyListeners(); } }
  }
  Future<void> login() async { await launchUrl(Uri.parse('$kBase/auth/app'), mode: LaunchMode.externalApplication); }
  Future<void> skipLogin() async { stage = Stage.years; await loadYears(); notifyListeners(); }
  Future<void> logout() async { (await SharedPreferences.getInstance()).remove('token'); token = null; stage = Stage.login; notifyListeners(); }

  Future<void> loadYears() async {
    msg = ''; final ps = await PhotoManager.requestPermissionExtend();
    if (!ps.hasAccess) { msg = 'אין הרשאה לגלריה. אפשרו גישה לתמונות בהגדרות.'; notifyListeners(); return; }
    busy = true; notifyListeners(); all = await Analyzer.list(); yearCounts = {};
    for (final s in all) { yearCounts[s.year] = (yearCounts[s.year] ?? 0) + 1; }
    chosenYears..clear()..addAll((yearCounts.keys.toList()..sort((a, b) => b.compareTo(a))).take(6)); busy = false; notifyListeners();
    final sp = await SharedPreferences.getInstance();
    if (all.isNotEmpty && results.isEmpty && !(sp.getBool('autoDone') ?? false)) { autoRun(); }
  }

  bool pendingScan = false; int perYear = 120; bool autoMode = false; int picksPerYear = 10;
  final BookCfg book = BookCfg(); bool pdfBusy = false; String pdfMsg = '';
  Future<void> exportPdf(List<String> objs) async {
    if (pdfBusy) return; pdfBusy = true; pdfMsg = 'מכין PDF, זה יכול לקחת דקה...'; notifyListeners();
    try { final ph = <Uint8List>[for (final o in objs) if (imgs[o] != null) imgs[o]!]; pdfMsg = await exportBookPdf(book, ph, [for (final o in objs) captionFor(o)]); }
    catch (e) { pdfMsg = 'הייצוא נכשל. נסו שוב עם פחות תמונות.'; }
    pdfBusy = false; notifyListeners();
  }
  String captionFor(String o) { for (final l in results.values) { for (final p in l) { if (p.obj == o) return p.r.caption; } } return ''; }
  List<Shot> _sampleOf(int per) {
    final sample = <Shot>[];
    for (final y in chosenYears) {
      final ys = all.where((s) => s.year == y).toList(); final step = ys.length / per;
      if (ys.length <= per) { sample.addAll(ys); } else { for (int i = 0; i < per; i++) { sample.add(ys[(i * step).floor()]); } }
    }
    return sample;
  }

  /// Entry point of "start analysis". With person filter on, first find faces in a small sample so the user marks the person BEFORE the full scan.
  Future<void> scan() async {
    if (usePerson && target == null) { await discover(); return; }
    analyzed = []; facesSeen = 0; await scanAll();
  }

  Future<void> discover() async {
    stage = Stage.scanning; analyzed = []; facesSeen = 0; fYear = null; prog = 0; notifyListeners();
    final pool = _sampleOf(14); final pre = <Shot>[];
    for (int i = 0; i < pool.length; i++) {
      msg = 'מחפש פנים בתמונות מהשנים שבחרתם: ${i + 1} מתוך ${pool.length}'; prog = (i + 1) / pool.length; notifyListeners();
      try { if (await Analyzer.analyze(pool[i])) { analyzed.add(pool[i]); if (pool[i].faces > 0) facesSeen++; pre.add(pool[i]); } } catch (_) {}
    }
    faceOptions = (pre.where((s) => s.faceCrop != null).toList()..sort((a, b) => (b.faceArea * b.sharp).compareTo(a.faceArea * a.sharp))).take(24).toList();
    msg = '';
    if (faceOptions.isEmpty) { await scanAll(); return; }
    pendingScan = true; stage = Stage.faces; notifyListeners();
  }

  Future<void> scanAll() async {
    stage = Stage.scanning; final pre = analyzed.toSet(); analyzed = analyzed.toList(); fYear = null; prog = 0; notifyListeners();
    final sample = _sampleOf(perYear);
    for (int i = 0; i < sample.length; i++) {
      msg = 'מנתח תמונה ${i + 1} מתוך ${sample.length}'; prog = (i + 1) / sample.length; notifyListeners();
      if (pre.contains(sample[i])) continue;
      try { if (await Analyzer.analyze(sample[i])) { analyzed.add(sample[i]); if (sample[i].faces > 0) facesSeen++; } } catch (_) {}
    }
    for (final y in chosenYears) { Analyzer.markDuplicates(analyzed.where((s) => s.year == y).toList()); }
    stage = Stage.ranking; msg = ''; notifyListeners();
    await rank();
  }

  /// One tap: whole gallery, every year, no person filter. Samples up to 300 photos per year, ranks, uploads the picks and drops them into the book.
  Future<void> setPicks(int n) async { picksPerYear = n; (await SharedPreferences.getInstance()).setInt('picksPerYear', n); notifyListeners(); }

  Future<void> autoRun() async {
    if (busy || all.isEmpty) return;
    autoMode = true; usePerson = false; target = null; perYear = 300; chosenYears..clear()..addAll(yearCounts.keys);
    (await SharedPreferences.getInstance()).setBool('autoDone', true);
    analyzed = []; facesSeen = 0; await scanAll();
    if (results.values.any((l) => l.isNotEmpty)) {
      if (token != null) { await uploadPicks(); if (cart.isNotEmpty) { book.pageLayouts = []; tab = 2; } }
      else { upMsg = 'הבחירה הושלמה. להעלאה ולספר צריך להתחבר עם Google.'; }
    }
    autoMode = false; perYear = 120; notifyListeners();
  }

  Future<void> pickTarget(Uint8List? t) async { target = t; if (pendingScan) { pendingScan = false; await scanAll(); } else { await rank(); } }


  /// Small JPEG for ranking: about 38KB at most, so a whole call stays far below the server body limit.
  Future<Uint8List> _rankThumb(AssetEntity a) async {
    final t = await Analyzer.thumb(a, 448, q: 70); if (t == null) return Uint8List(0);
    if (t.length * 4 ~/ 3 < 52000) return t;
    final im = img.decodeJpg(t) ?? img.decodeImage(t); if (im == null) return t;
    return Analyzer.jpeg(im, maxB64: 50000);
  }

  /// Sends the candidates in groups whose total payload stays under about 1MB; splits further on 413.
  Future<(int, List<RankRow>)> _rankBatched(List<Uint8List> thumbs, {int budget = 1000000}) async {
    final groups = <List<int>>[]; var cur = <int>[]; int sum = 0;
    for (int i = 0; i < thumbs.length; i++) {
      final sz = thumbs[i].length * 4 ~/ 3 + 8;
      if (cur.isNotEmpty && (sum + sz > budget || cur.length >= 23)) { groups.add(cur); cur = <int>[]; sum = 0; }
      cur.add(i); sum += sz;
    }
    if (cur.isNotEmpty) groups.add(cur);
    final all = <RankRow>[];
    for (final g in groups) {
      final (code, rows) = await Api.rank([for (final i in g) thumbs[i]], target, kPromptHe);
      if (code == 413 && budget > 150000 && g.length > 1) {
        final (c2, r2) = await _rankBatched([for (final i in g) thumbs[i]], budget: budget ~/ 2);
        if (c2 != 200) return (c2, all);
        for (final r in r2) { all.add(RankRow(g[r.i], r.score, r.match, r.faces, r.smile, r.eyes, r.scene, r.caption, r.reason)); }
        continue;
      }
      if (code != 200) return (code, all);
      for (final r in rows) { if (r.i < 0 || r.i >= g.length) continue; all.add(RankRow(g[r.i], r.score, r.match, r.faces, r.smile, r.eyes, r.scene, r.caption, r.reason)); }
    }
    return (200, all);
  }

  Future<void> rank() async {
    stage = Stage.ranking; results.clear(); fYear = null; notifyListeners(); int done = 0;
    for (final y in chosenYears.toList()..sort((a, b) => b.compareTo(a))) {
      msg = 'הסוכן בוחר את הטובות ביותר ל-$y'; prog = done / chosenYears.length; notifyListeners(); done++;
      var cands = analyzed.where((s) => s.year == y && !s.dup).toList()..sort((a, b) => b.tech.compareTo(a.tech));
      if (target != null) { final wf = cands.where((s) => s.faces > 0).toList(); if (wf.length >= 3) cands = wf; }
      cands = cands.take(23).toList(); if (cands.isEmpty) continue;
      final thumbs = <Uint8List>[];
      for (final c in cands) { thumbs.add(await _rankThumb(c.a)); }
      (int, List<RankRow>) res = (0, <RankRow>[]);
      for (int a = 0; a < 4; a++) { try { res = await _rankBatched(thumbs); } catch (_) { res = (0, <RankRow>[]); } if (res.$1 != 429 && res.$1 != 502) break; await Future.delayed(const Duration(seconds: 15)); }
      if (res.$1 != 200) { msg = res.$1 == 429 ? 'מגבלת הסוכן הושגה, נסו שוב בעוד דקה או מחר' : 'שגיאת שרת (${res.$1})'; continue; }
      final picks = <Pick>[];
      for (final r in res.$2) { if (r.i < 0 || r.i >= cands.length) continue; if (target != null && r.match < 40) continue; final sc = target != null ? 0.5 * r.score + 0.5 * r.match : r.score.toDouble(); picks.add(Pick(cands[r.i], r, thumbs[r.i], sc)); }
      picks.sort((a, b) => b.score.compareTo(a.score)); results[y] = picks.take(picksPerYear).toList();
    }
    stage = Stage.results; prog = 1; notifyListeners();
  }

  Future<void> uploadPicks() async {
    if (token == null) { upMsg = 'להעלאה צריך להתחבר עם Google'; notifyListeners(); return; }
    final list = results.values.expand((e) => e).toList(); int ok = list.where((p) => p.obj != null).length, fail = 0; busy = true;
    final okExt = RegExp(r'\.(jpe?g|png|webp|heic|heif)$', caseSensitive: false);
    for (int i = 0; i < list.length; i++) {
      if (list[i].obj != null) continue;
      upMsg = 'מעלה ${i + 1} מתוך ${list.length}'; notifyListeners();
      String? o; final a = list[i].s.a;
      try {
        final f = await a.originFile; var name = (await a.titleAsync).trim(); if (name.isEmpty) name = 'photo.jpg';
        if (f != null && okExt.hasMatch(name) && await f.length() <= 24 * 1024 * 1024) { o = await Api.upload(f, name, token!, (_) {}); }
        if (o == null) {
          // fallback: re-encode on device (large, odd-format or extension-less originals) and retry once
          final b = await a.thumbnailDataWithSize(const ThumbnailSize(3000, 3000), quality: 90);
          if (b != null) {
            final base = name.replaceAll(RegExp(r'\.[A-Za-z0-9]{1,5}$'), '');
            final tmp = File('${Directory.systemTemp.path}/up_${DateTime.now().microsecondsSinceEpoch}.jpg'); await tmp.writeAsBytes(b);
            try { o = await Api.upload(tmp, '${base.isEmpty ? 'photo' : base}.jpg', token!, (_) {}); } finally { try { await tmp.delete(); } catch (_) {} }
          }
        }
      } catch (_) {}
      if (o != null) { list[i].obj = o; cart.add(o); imgs[o] = list[i].thumb; if (!album.contains(o)) album.insert(0, o); ok++; } else { fail++; }
    }
    upOk = ok; busy = false; upMsg = 'הועלו $ok תמונות' + (fail > 0 ? ', $fail נכשלו. לחצו "העלו שוב" לנסות את אלה שנכשלו' : '') + '. הן ממתינות בענן הפרטי שלכם.'; notifyListeners();
  }
  Future<void> loadAlbum() async {
    if (token == null) { albumMsg = 'כדי לראות את האלבום צריך להתחבר עם Google'; notifyListeners(); return; }
    albumBusy = true; albumMsg = ''; notifyListeners(); album = await Api.list(token!);
    if (album.isEmpty) albumMsg = 'עוד אין תמונות באלבום. סרקו והעלו נבחרות.';
    notifyListeners();
    for (final o in album) { if (imgs.containsKey(o)) continue; final b = await Api.get(token!, o); if (b != null) { imgs[o] = b; notifyListeners(); } }
    albumBusy = false; notifyListeners();
  }
  void setTab(int t) { tab = t; if (t >= 1 && album.isEmpty && !albumBusy) loadAlbum(); notifyListeners(); }
  void restart() { stage = Stage.years; target = null; pendingScan = false; results.clear(); upMsg = ''; notifyListeners(); }
}

/// Surface per screen: the album tab and every scan stage after login are dark (ink); login, book and cart are light (cream).
bool darkFor(Stage s, int tab) => tab == 1 ? true : (tab >= 2 ? false : s != Stage.login);
const double _kHead = 52;

class SmileyApp extends StatelessWidget {
  const SmileyApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'SmileyON', debugShowCheckedModeBanner: false, locale: const Locale('he'), theme: buildTheme(),
        builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
        home: const Home(),
      );
}

class Home extends StatefulWidget { final AppState? state; final int startPage; const Home({super.key, this.state, this.startPage = 0}); @override State<Home> createState() => _HomeState(); }

class _HomeState extends State<Home> {
  late final AppState st = widget.state ?? AppState();
  bool _prepping = false;
  late final _pc = PageController(viewportFraction: 0.92, initialPage: widget.startPage);
  @override void initState() { super.initState(); if (widget.state == null) st.init(); }

  Widget _title(String t, {String? sub}) => Builder(builder: (c) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Rise(t, style: dx(30, h: 1.15)),
        if (sub != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(sub, style: tx(13.5, color: fgOf(c).withValues(alpha: 0.62), h: 1.4))),
      ]));

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: st, builder: (c, _) {
        Widget body; String key;
        switch (st.stage) {
          case Stage.login: body = _login(); key = 'login'; break;
          case Stage.years: body = _years(); key = 'years'; break;
          case Stage.scanning: case Stage.ranking: body = _progress(); key = 'prog'; break;
          case Stage.faces: body = _faces(); key = 'faces'; break;
          case Stage.results: body = _results(); key = 'res'; break;
        }
        // Stage switch: the incoming stage rises from 6% below, the outgoing one fades while drifting 3% up (400ms). Tab switch: plain cross-fade (350ms).
        final rm = reduceMotion(c), sk = ValueKey(key);
        final scanBody = AnimatedSwitcher(duration: rm ? Duration.zero : const Duration(milliseconds: 400), switchInCurve: kOut, switchOutCurve: kOut,
            transitionBuilder: (w, a) => FadeTransition(opacity: a, child: SlideTransition(position: Tween(begin: Offset(0, w.key == sk ? 0.06 : -0.03), end: Offset.zero).animate(a), child: w)),
            child: KeyedSubtree(key: sk, child: Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 8), child: body)));
        final pages = <Widget>[scanBody, _album(), _book(), _cart()];
        final login = st.stage == Stage.login, dark = darkFor(st.stage, st.tab);
        final tabs = AnimatedSwitcher(duration: rm ? Duration.zero : const Duration(milliseconds: 350), switchInCurve: kOut, switchOutCurve: kOut,
            transitionBuilder: (w, a) => FadeTransition(opacity: a, child: w), child: KeyedSubtree(key: ValueKey(st.tab), child: pages[st.tab]));
        // extendBody: the surface runs under the floating glass nav. The page area stops at the nav's top edge (Scaffold reports the nav as bottom padding), so no control sits under it; the transparent header floats over the top.
        return Scaffold(
          backgroundColor: dark ? kInk : kCream, extendBody: true,
          body: Surface(dark: dark, child: Builder(builder: (c) {
            final pad = MediaQuery.paddingOf(c);
            return Stack(children: [
              Positioned.fill(child: Padding(padding: EdgeInsets.only(top: pad.top + _kHead, bottom: pad.bottom), child: MediaQuery.removePadding(context: c, removeTop: true, removeBottom: true, child: tabs))),
              Positioned(top: pad.top, left: 0, right: 0, height: _kHead, child: _header(c)),
            ]);
          })),
          bottomNavigationBar: login ? null : SafeArea(child: GlassNav(index: st.tab, onTap: st.setTab, items: [
            const NavItem(Icons.auto_awesome_rounded, 'סריקה'),
            const NavItem(Icons.photo_library_rounded, 'אלבום'),
            const NavItem(Icons.menu_book_rounded, 'ספר'),
            NavItem(Icons.shopping_bag_rounded, 'עגלה', badge: st.cart.length),
          ])),
        );
      });

  // Transparent header, coloured by the surface beneath it: wordmark, build label, logout.
  Widget _header(BuildContext c) { final fg = fgOf(c); return Padding(padding: const EdgeInsets.fromLTRB(20, 4, 12, 0), child: Row(children: [
        const Wordmark(size: 20),
        const SizedBox(width: 10),
        Text('v0.9.0 (12)', style: tx(11.5, w: 500, color: fg.withValues(alpha: 0.5))),
        const Spacer(),
        if (st.token != null) Pressable(onTap: st.logout, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10), child: Text('יציאה', style: tx(14, w: 600, color: fg.withValues(alpha: 0.72))))),
      ])); }

  Widget _tile(String o, {bool sel = false, VoidCallback? onTap, int i = 0}) => Reveal(i: i % 9, dy: 0.03, child: Pressable(onTap: onTap, child: Stack(fit: StackFit.expand, children: [
        ClipRRect(borderRadius: BorderRadius.circular(18), child: st.imgs[o] != null ? Image.memory(st.imgs[o]!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0x1F655F53), child: Icon(Icons.image_not_supported_rounded, color: kMut))) : ColoredBox(color: const Color(0x1F655F53), child: reduceMotion(context) ? null : const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))))),
        if (sel) Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), border: Border.all(color: kSun, width: 3)))),
        Positioned(top: 8, left: 8, child: AnimatedScale(scale: sel ? 1 : 0, duration: const Duration(milliseconds: 220), curve: kOut, child: Container(width: 26, height: 26, decoration: const BoxDecoration(color: kSun, shape: BoxShape.circle), child: const Icon(Icons.check_rounded, size: 17, color: kInk)))),
      ])));

  Widget _empty(IconData icon, String t, String sub) => Center(child: Padding(padding: const EdgeInsets.all(32), child: Reveal(child: Column(mainAxisSize: MainAxisSize.min, children: [
        EmptyArt(icon), const SizedBox(height: 16),
        Text(t, textAlign: TextAlign.center, style: tx(18, w: 700)), const SizedBox(height: 6),
        Text(sub, textAlign: TextAlign.center, style: tx(14, color: kMut, h: 1.45)),
      ]))));

  Widget _album() => Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 0), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _title(st.album.isEmpty ? 'האלבום שלי' : 'האלבום שלי · ${st.album.length}', sub: 'נשמר בענן פרטי של Google, רק אתם רואים. נמחק אוטומטית אחרי 14 יום. לחצו על תמונה כדי להוסיף לעגלה ולספר.'),
        const SizedBox(height: 10),
        if (st.albumBusy) const ClipRRect(borderRadius: BorderRadius.all(Radius.circular(8)), child: LinearProgressIndicator(minHeight: 5)),
        if (st.albumMsg.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(st.albumMsg, style: tx(13, color: kMut))),
        Expanded(child: st.album.isEmpty && !st.albumBusy ? _empty(Icons.photo_library_outlined, 'עוד אין תמונות', 'העלו תמונות נבחרות מלשונית הסריקה והן יופיעו כאן.') : GridView.count(crossAxisCount: 3, mainAxisSpacing: 8, crossAxisSpacing: 8, padding: const EdgeInsets.only(bottom: 8), children: [for (int i = 0; i < st.album.length; i++) _tile(st.album[i], i: i, sel: st.cart.contains(st.album[i]), onTap: () { final o = st.album[i]; st.cart.contains(o) ? st.cart.remove(o) : st.cart.add(o); st.notifyListeners(); })])),
        Padding(padding: const EdgeInsets.only(bottom: 6), child: BrandButton('רענון', icon: Icons.refresh_rounded, ghost: true, onTap: st.albumBusy ? null : st.loadAlbum)),
      ]));

  Widget _coverPreview() {
    final b = st.book;
    return Padding(padding: const EdgeInsets.all(20), child: Center(child: AspectRatio(aspectRatio: b.aspect * 1.05,
        child: DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), boxShadow: [BoxShadow(blurRadius: 30, offset: const Offset(0, 14), color: kInk.withOpacity(0.28))]),
            child: ClipRRect(borderRadius: BorderRadius.circular(6), child: Row(children: [
              Expanded(flex: 1, child: SizedBox.expand(child: CustomPaint(painter: SpinePainter(b)))),
              Expanded(flex: 20, child: SizedBox.expand(child: CustomPaint(painter: FrontPainter(b)))),
            ]))))));
  }

  void _editCover() {
    final b = st.book;
    showModalBottomSheet(context: context, isScrollControlled: true, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: StatefulBuilder(builder: (ctx, set) {
      void upd(VoidCallback f) { f(); b.save(); st.notifyListeners(); set(() {}); }
      return Padding(padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(ctx).viewInsets.bottom + 20), child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('עיצוב כריכה', style: tx(22, w: 800)),
        const SizedBox(height: 12),
        Center(child: SizedBox(height: 180, child: AspectRatio(aspectRatio: b.aspect, child: DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), boxShadow: [BoxShadow(blurRadius: 18, offset: const Offset(0, 8), color: kInk.withOpacity(0.25))]), child: ClipRRect(borderRadius: BorderRadius.circular(6), child: CustomPaint(painter: FrontPainter(b))))))),
        const SizedBox(height: 14),
        TextFormField(initialValue: b.title, decoration: const InputDecoration(labelText: 'כותרת'), onChanged: (v) => upd(() => b.title = v)),
        const SizedBox(height: 8),
        TextFormField(initialValue: b.subtitle, decoration: const InputDecoration(labelText: 'כותרת משנה'), onChanged: (v) => upd(() => b.subtitle = v)),
        const SizedBox(height: 8),
        TextFormField(initialValue: b.spine, decoration: const InputDecoration(labelText: 'כיתוב לשדרה (ריק = הכותרת)'), onChanged: (v) => upd(() => b.spine = v)),
        const SizedBox(height: 16),
        Text('עיצוב רקע', style: tx(15, w: 700)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [for (int i = 0; i < kCoverStyles.length; i++) Pill(kCoverStyles[i], selected: b.style == i, onTap: () => upd(() => b.style = i))]),
        const SizedBox(height: 16),
        Text('צבעים', style: tx(15, w: 700)),
        const SizedBox(height: 8),
        Wrap(spacing: 12, runSpacing: 12, children: [for (int i = 0; i < kCoverColors.length; i++) Pressable(onTap: () => upd(() => b.color = i), child: AnimatedContainer(duration: const Duration(milliseconds: 200), curve: kOut, width: 46, height: 46, decoration: BoxDecoration(color: kCoverColors[i].bg, shape: BoxShape.circle, border: Border.all(color: b.color == i ? kInk : Colors.black12, width: b.color == i ? 3.5 : 1)), child: Center(child: Text('א', style: tx(16, w: 800, color: kCoverColors[i].fg)))))]),
        const SizedBox(height: 16),
        SegmentedButton<int>(segments: const [ButtonSegment(value: 0, label: Text('A4 לאורך')), ButtonSegment(value: 1, label: Text('ריבוע 21x21'))], selected: {b.fmt}, onSelectionChanged: (s) => upd(() => b.fmt = s.first)),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: b.spineOn, onChanged: (v) => upd(() => b.spineOn = v), title: Text('כיתוב על השדרה', style: tx(15, w: 600))),
        BrandButton('סיום', onTap: () => Navigator.pop(ctx)),
      ])));
    })));
  }

  void _pickLayout(int pageIdx, List<Uint8List?> photos, List<String> caps) {
    final b = st.book; final pool = poolFor(b.fmt);
    final cur = flowPages(b.pageLayouts, b.fmt, photos, caps, b.aspect);
    showModalBottomSheet(context: context, isScrollControlled: true, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: SizedBox(height: MediaQuery.of(ctx).size.height * 0.7, child: Column(children: [
      Padding(padding: const EdgeInsets.all(12), child: Text('סידור עמוד ${pageIdx + 1}', style: tx(20, w: 800))),
      Expanded(child: GridView.count(crossAxisCount: 3, padding: const EdgeInsets.all(14), mainAxisSpacing: 10, crossAxisSpacing: 10, childAspectRatio: 0.72, children: [
        for (final l in pool) LayoutThumb(layout: l, aspect: b.aspect, selected: cur[pageIdx].layout.id == l.id, onTap: () {
          final eff = cur.map((p) => p.layout.id).toList(); eff[pageIdx] = l.id; b.pageLayouts = eff; b.save(); st.notifyListeners(); Navigator.pop(ctx);
        }),
      ])),
    ]))));
  }

  Widget _book() {
    final objs = (st.cart.isNotEmpty ? st.cart.toList() : st.album).where((o) => st.imgs[o] != null).toList();
    final b = st.book; final photos = <Uint8List?>[for (final o in objs) st.imgs[o]]; final caps = <String>[for (final o in objs) st.captionFor(o)];
    final flow = flowPages(b.pageLayouts, b.fmt, photos, caps, b.aspect);
    if (!_prepping && photos.any((p) => p != null && infoOf(p) == null)) { _prepping = true; prepInfos(photos).then((_) { _prepping = false; if (mounted) st.notifyListeners(); }); }
    return Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 0), child: Row(children: [
        Expanded(child: BrandButton('עיצוב כריכה', icon: Icons.palette_rounded, ghost: true, onTap: _editCover)),
        const SizedBox(width: 10),
        Expanded(child: BrandButton('ייצוא PDF', icon: Icons.picture_as_pdf_rounded, onTap: (objs.isEmpty || st.pdfBusy) ? null : () => st.exportPdf(objs))),
      ])),
      if (st.pdfBusy) const Padding(padding: EdgeInsets.fromLTRB(20, 10, 20, 0), child: ClipRRect(borderRadius: BorderRadius.all(Radius.circular(8)), child: LinearProgressIndicator(minHeight: 5))),
      if (st.pdfMsg.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 0), child: Text(st.pdfMsg, style: tx(13, color: kMut))),
      Padding(padding: const EdgeInsets.fromLTRB(20, 12, 12, 0), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Expanded(child: Text(objs.isEmpty ? 'הספר ריק. הוסיפו תמונות מהאלבום.' : 'כריכה + ${flow.length} עמודים · ${objs.length} תמונות', style: tx(14, w: 700))),
        if (b.pageLayouts.isNotEmpty) TextButton(onPressed: () { b.pageLayouts = []; b.save(); st.notifyListeners(); }, child: Text('סידור אוטומטי', style: tx(14, w: 700))),
      ])),
      Expanded(child: PageView.builder(controller: _pc, itemCount: flow.length + 1, itemBuilder: (c, i) {
        if (i == 0) return _coverPreview();
        final k = i - 1;
        return Padding(padding: const EdgeInsets.fromLTRB(8, 12, 8, 8), child: Column(children: [
          Expanded(child: Center(child: DecoratedBox(decoration: BoxDecoration(boxShadow: [BoxShadow(blurRadius: 24, offset: const Offset(0, 10), color: kInk.withOpacity(0.2))]), child: BookPageView(page: flow[k], photos: photos, caps: caps, aspect: b.aspect)))),
          const SizedBox(height: 10),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Expanded(child: Text('עמוד ${k + 1} מתוך ${flow.length} · ${flow[k].layout.name}', style: tx(12.5, color: kMut), overflow: TextOverflow.ellipsis)),
            SizedBox(width: 170, child: BrandButton('סידור עמוד', icon: Icons.dashboard_customize_rounded, ghost: true, onTap: () => _pickLayout(k, photos, caps))),
          ]),
        ]));
      })),
    ]);
  }

  Widget _cart() => Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 0), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _title('עגלה · ${st.cart.length}', sub: 'הסרה: לחיצה על תמונה. תשלום והדפסה עוד לא מחוברים, ולכן אין חיוב.'),
        const SizedBox(height: 10),
        Expanded(child: st.cart.isEmpty ? _empty(Icons.shopping_bag_outlined, 'העגלה ריקה', 'בחרו תמונות באלבום והן יופיעו כאן.') : GridView.count(crossAxisCount: 3, mainAxisSpacing: 8, crossAxisSpacing: 8, children: [for (int i = 0; i < st.cart.length; i++) _tile(st.cart.elementAt(i), i: i, onTap: () { st.cart.remove(st.cart.elementAt(i)); st.notifyListeners(); })])),
        Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: const BrandButton('המשך להזמנה (בקרוב)')),
      ]));

  Widget _login() => Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(height: 170, child: Stack(alignment: Alignment.center, children: [
          Positioned(right: 20, top: 14, child: _heroCard(-0.12, kSunDeep, Icons.wb_sunny_rounded)),
          Positioned(left: 20, top: 30, child: _heroCard(0.1, kSun2, Icons.landscape_rounded)),
          _heroCard(0, kSun, Icons.photo_camera_rounded, big: true),
        ])),
        const SizedBox(height: 18),
        Reveal(i: 1, child: Text('הספר הכי יפה,', textAlign: TextAlign.center, style: tx(32, w: 800, h: 1.1))),
        Reveal(i: 2, child: Text('בלי מאמץ', textAlign: TextAlign.center, style: tx(32, w: 800, h: 1.2))),
        const SizedBox(height: 12),
        Reveal(i: 3, child: Text('האפליקציה סורקת את הגלריה במכשיר, מזהה פנים וחדות, מקבצת לפי שנים ובוחרת את התמונות הטובות ביותר. רק המועמדות המסוננות נשלחות.', textAlign: TextAlign.center, style: tx(15, color: kMut, h: 1.5))),
        const SizedBox(height: 28),
        Reveal(i: 4, child: BrandButton('התחברות עם Google', icon: Icons.login_rounded, onTap: st.login)),
        const SizedBox(height: 10),
        Reveal(i: 5, child: BrandButton('המשך בלי התחברות (ללא העלאה)', ghost: true, onTap: st.skipLogin)),
      ]);

  Widget _heroCard(double rot, Color c, IconData e, {bool big = false}) => Transform.rotate(angle: rot, child: Container(width: big ? 120 : 84, height: big ? 140 : 100, alignment: Alignment.center,
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22), boxShadow: [BoxShadow(color: kInk.withOpacity(0.14), blurRadius: 24, offset: const Offset(0, 12))]),
      child: Container(width: big ? 100 : 68, height: big ? 118 : 80, alignment: Alignment.center, decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), color: c), child: Icon(e, size: big ? 46 : 30, color: kInk))));

  Widget _years() {
    final ys = st.yearCounts.keys.toList()..sort((a, b) => b.compareTo(a));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _title('בחרו שנים', sub: st.all.isEmpty ? null : 'בגלריה ${Analyzer.total} תמונות, ${st.all.length} מתאימות לניתוח' + (Analyzer.skipSmall + Analyzer.skipShot > 0 ? ' (דולגו ${Analyzer.skipSmall} קטנות מדי ו-${Analyzer.skipShot} צילומי מסך)' : '') + '. סרטונים לא נכללים.'),
      const SizedBox(height: 10),
      if (st.msg.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(st.msg, style: tx(13.5, color: kBad))),
      if (st.busy) const Padding(padding: EdgeInsets.only(bottom: 8), child: ClipRRect(borderRadius: BorderRadius.all(Radius.circular(8)), child: LinearProgressIndicator(minHeight: 5))),
      SizedBox(height: 40, child: ListView(scrollDirection: Axis.horizontal, children: [
        Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: Pill('כל השנים', selected: ys.isNotEmpty && st.chosenYears.length == ys.length, onTap: () { st.chosenYears..clear()..addAll(ys); st.notifyListeners(); })),
        Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: Pill('שנה אחרונה', selected: ys.isNotEmpty && st.chosenYears.length == 1 && st.chosenYears.contains(ys.first), onTap: () { st.chosenYears..clear()..addAll(ys.take(1)); st.notifyListeners(); })),
        Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: Pill('3 שנים אחרונות', selected: ys.length > 1 && st.chosenYears.length == 3 && ys.take(3).every(st.chosenYears.contains), onTap: () { st.chosenYears..clear()..addAll(ys.take(3)); st.notifyListeners(); })),
        Pill('נקה', selected: false, onTap: () { st.chosenYears.clear(); st.notifyListeners(); }),
      ])),
      const SizedBox(height: 10),
      Expanded(child: ListView(padding: const EdgeInsets.only(bottom: 8), children: [for (int i = 0; i < ys.length; i++) _yearRow(ys[i], i)])),
      Padding(padding: const EdgeInsets.only(bottom: 8), child: Row(children: [
        Text('תמונות לשנה:', style: tx(14, w: 700)), const SizedBox(width: 10),
        for (final n in const [3, 6, 10, 15]) Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: Pill('$n', selected: st.picksPerYear == n, onTap: () => st.setPicks(n))),
      ])),
      Panel(padding: const EdgeInsets.fromLTRB(16, 8, 8, 8), child: Row(children: [
        if (st.usePerson && st.target != null) Padding(padding: const EdgeInsetsDirectional.only(end: 10), child: ClipOval(child: Image.memory(st.target!, width: 38, height: 38, fit: BoxFit.cover))),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('סינון לפי אדם', style: tx(15, w: 700)),
          Text(st.usePerson ? (st.target != null ? 'האדם סומן. נבחרות רק תמונות שלו' : 'קודם בוחרים את הפנים של האדם') : 'כבוי: נבחרות הטובות ביותר מכולם', style: tx(12.5, color: kMut)),
        ])),
        if (st.usePerson && st.target != null) TextButton(onPressed: st.busy ? null : st.discover, child: Text('החליפו', style: tx(13, w: 700))),
        Switch(value: st.usePerson, onChanged: (v) { st.usePerson = v; if (!v) st.target = null; st.notifyListeners(); if (v && st.target == null && st.chosenYears.isNotEmpty && !st.busy) st.discover(); }),
      ])),
      const SizedBox(height: 10),
      if (st.usePerson && st.target == null) Padding(padding: const EdgeInsets.only(bottom: 8), child: BrandButton('בחרו את הפנים', icon: Icons.face_rounded, ghost: true, onTap: st.chosenYears.isEmpty || st.busy ? null : st.discover)),
      Padding(padding: const EdgeInsets.only(bottom: 8), child: BrandButton('סריקה אוטומטית של כל הגלריה', icon: Icons.bolt_rounded, onTap: st.busy || st.all.isEmpty ? null : st.autoRun)),
      BrandButton('התחל ניתוח ידני', ghost: true, icon: Icons.tune_rounded, onTap: st.chosenYears.isEmpty || st.busy ? null : st.scan),
      if (st.all.isEmpty && !st.busy) TextButton(onPressed: st.loadYears, child: Text('טען שוב / בקשת הרשאה', style: tx(14, w: 600))),
    ]);
  }

  Widget _yearRow(int y, int i) {
    final sel = st.chosenYears.contains(y);
    return Reveal(i: i, dy: 0.03, child: Padding(padding: const EdgeInsets.only(bottom: 8), child: Pressable(onTap: () { sel ? st.chosenYears.remove(y) : st.chosenYears.add(y); st.notifyListeners(); }, child: AnimatedContainer(
      duration: const Duration(milliseconds: 220), curve: kOut, padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(color: sel ? Colors.white : Colors.white.withOpacity(0.7), borderRadius: BorderRadius.circular(20), border: Border.all(color: sel ? kSun : Colors.transparent, width: 2), boxShadow: [BoxShadow(color: kInk.withOpacity(sel ? 0.10 : 0.04), blurRadius: sel ? 22 : 12, offset: const Offset(0, 6))]),
      child: Row(children: [
        Text('$y', style: tx(24, w: 800)), const SizedBox(width: 14),
        Expanded(child: Text('${st.yearCounts[y]} תמונות בגלריה', style: tx(14, color: kMut))),
        AnimatedContainer(duration: const Duration(milliseconds: 220), curve: kOut, width: 28, height: 28, decoration: BoxDecoration(color: sel ? kSun : null, shape: BoxShape.circle, border: sel ? null : Border.all(color: kMut.withValues(alpha: 0.4), width: 2)), child: sel ? const Icon(Icons.check_rounded, size: 18, color: kInk) : null),
      ])))));
  }

  Widget _progress() {
    final scanning = st.stage == Stage.scanning;
    Widget step(String t, bool done, bool cur, int i) => Reveal(i: i, dy: 0.03, child: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(children: [
      AnimatedSwitcher(duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 250), child: done ? Container(key: const ValueKey('d'), width: 24, height: 24, decoration: const BoxDecoration(color: kOk, shape: BoxShape.circle), child: const Icon(Icons.check_rounded, size: 16, color: kPaper)) : (cur ? (reduceMotion(context) ? Container(key: const ValueKey('c'), width: 24, height: 24, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: kSun, width: 3))) : const SizedBox(key: ValueKey('c'), width: 24, height: 24, child: Padding(padding: EdgeInsets.all(3), child: CircularProgressIndicator(strokeWidth: 3)))) : Container(key: const ValueKey('p'), width: 24, height: 24, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: kMut.withValues(alpha: 0.4), width: 2))))),
      const SizedBox(width: 12), Expanded(child: Text(t, style: tx(14, w: cur ? 700 : 500, color: done || cur ? kInk : kMut))),
    ])));
    return SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 16),
      StoryBars(count: 2, active: scanning ? 0 : 1, value: st.prog),
      const SizedBox(height: 18),
      Text('${(st.prog * 100).round()}%', textAlign: TextAlign.center, style: dx(72, w: 600)),
      const SizedBox(height: 18),
      Text('הסוכן עובד על המכשיר שלכם', textAlign: TextAlign.center, style: tx(22, w: 800)),
      const SizedBox(height: 6),
      Text(st.msg, textAlign: TextAlign.center, style: tx(14.5, color: kMut)),
      if (st.analyzed.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text('נותחו ${st.analyzed.length} תמונות, ב-${st.facesSeen} מהן זוהו פנים', textAlign: TextAlign.center, style: tx(13, color: kMut))),
      const SizedBox(height: 18),
      Panel(child: Column(children: [
        step('חדות וחשיפה בכל תמונה (על המכשיר)', !scanning, scanning, 0),
        step('כפילויות ותמונות דומות (על המכשיר)', !scanning, scanning, 1),
        step('פנים, חיוך ועיניים פקוחות (ML Kit על המכשיר)', !scanning, scanning, 2),
        step('בחירת הטובות ביותר לכל שנה (סוכן Gemini, רק מועמדות מסוננות)', false, !scanning, 3),
      ])),
      const SizedBox(height: 14),
      BrandButton('הנחיית הסוכן', icon: Icons.psychology_rounded, ghost: true, onTap: _showPrompt),
    ]));
  }

  void _showPrompt() => showDialog(context: context, builder: (c) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(title: Text('הנחיית הסוכן', style: tx(20, w: 800)), content: SingleChildScrollView(child: Text(kPromptHe, style: tx(14, h: 1.5))), actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text('סגור', style: tx(14, w: 700)))])));

  Widget _faces() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _title('מי האדם שמחפשים?', sub: 'לחצו על הפנים שלו פעם אחת. הסריקה המלאה תתמקד בו.'),
        const SizedBox(height: 12),
        Expanded(child: GridView.count(crossAxisCount: 3, mainAxisSpacing: 10, crossAxisSpacing: 10, children: [for (int i = 0; i < st.faceOptions.length; i++) Reveal(i: i % 9, dy: 0.03, child: Pressable(onTap: () => st.pickTarget(st.faceOptions[i].faceCrop), child: ClipRRect(borderRadius: BorderRadius.circular(22), child: Image.memory(st.faceOptions[i].faceCrop!, fit: BoxFit.cover))))])),
        Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: BrandButton('דלגו: בלי סינון לפי אדם', ghost: true, onTap: () => st.pickTarget(null))),
      ]);

  Widget _bar(String t, num v, {String? suffix}) => Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Row(children: [
        SizedBox(width: 118, child: Text(t, style: tx(13, color: kMut))),
        Expanded(child: TweenAnimationBuilder<double>(tween: Tween(end: (v / 100).clamp(0.0, 1.0).toDouble()), duration: const Duration(milliseconds: 650), curve: kOut, builder: (_, x, __) => ClipRRect(borderRadius: BorderRadius.circular(8), child: LinearProgressIndicator(value: x, minHeight: 8, color: scoreColor(v), backgroundColor: kInk.withValues(alpha: 0.08))))),
        SizedBox(width: 44, child: Text(suffix ?? '${v.round()}', textAlign: TextAlign.end, style: tx(13, w: 700))),
      ]));

  void _why(Pick p, int y) {
    final peers = st.analyzed.where((s) => s.year == y && !identical(s, p.s)).toList();
    int minD = 64; for (final o in peers) { final d = Analyzer.hd(o.hash, p.s.hash); if (d < minD) minD = d; }
    final uniq = peers.isEmpty ? 100 : (minD * 100 / 12).clamp(0, 100);
    final s = p.s; final r = p.r;
    showModalBottomSheet(context: context, isScrollControlled: true, builder: (c) => Directionality(textDirection: TextDirection.rtl, child: SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 20), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [ClipRRect(borderRadius: BorderRadius.circular(18), child: Image.memory(p.thumb, width: 96, height: 96, fit: BoxFit.cover)), const SizedBox(width: 14), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Row(children: [CountUp(p.score.round(), style: tx(34, w: 800, color: scoreColor(p.score))), Text(' / 100', style: tx(14, color: kMut))]), Text(r.caption, style: tx(15, w: 600)), Text('שנה $y${r.scene.isNotEmpty ? ' · ${r.scene}' : ''}', style: tx(12.5, color: kMut))]))]),
      const SizedBox(height: 16),
      Text('למה נבחרה?', style: tx(16, w: 800)),
      const SizedBox(height: 4),
      Text(r.reason.isNotEmpty ? r.reason : 'הסוכן לא החזיר נימוק לתמונה הזו.', style: tx(14.5, h: 1.5)),
      const SizedBox(height: 16),
      Text('פירוט הציון', style: tx(16, w: 800)),
      const SizedBox(height: 4),
      _bar('ציון הסוכן (Gemini)', r.score),
      if (st.target != null) _bar('התאמה לאדם', r.match),
      _bar('חדות (מכשיר)', s.sharp),
      _bar('חשיפה (מכשיר)', s.expo),
      _bar('חיוך (מכשיר)', s.smile * 100),
      _bar('עיניים פקוחות (מכשיר)', s.eyes * 100),
      _bar('ייחודיות (מכשיר)', uniq),
      const SizedBox(height: 6),
      Text('פנים שזוהו: ${s.faces} (מכשיר), ${r.faces} (סוכן). חיוך לפי הסוכן: ${r.smile}, עיניים: ${r.eyes}', style: tx(12.5, color: kMut)),
      const SizedBox(height: 4),
      Text('הציון הסופי = ${st.target != null ? '50% ציון הסוכן + 50% התאמה לאדם' : 'ציון הסוכן'}. הנתונים מהמכשיר נשלחו לסינון המועמדות בלבד.', style: tx(12.5, color: kMut)),
    ])))));
  }

  Widget _results() {
    final allYs = st.results.keys.toList()..sort((a, b) => b.compareTo(a));
    final ys = st.fYear == null ? allYs : allYs.where((y) => y == st.fYear).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _title('הנבחרות שלכם'),
      const SizedBox(height: 10),
      if (st.msg.isNotEmpty) Text(st.msg, style: tx(13.5, color: kBad)),
      SizedBox(height: 40, child: ListView(scrollDirection: Axis.horizontal, children: [
        Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: Pill('כל השנים', selected: st.fYear == null, onTap: () { st.fYear = null; st.notifyListeners(); })),
        for (final y in allYs) Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: Pill('$y', selected: st.fYear == y, onTap: () { st.fYear = y; st.notifyListeners(); })),
      ])),
      Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(children: [
        if (st.target != null) Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: ClipOval(child: Image.memory(st.target!, width: 32, height: 32, fit: BoxFit.cover))),
        Expanded(child: Text(st.target != null ? 'מסוננות לפי האדם שסימנתם' : 'ללא סינון לפי אדם', style: tx(13, color: kMut))),
        if (st.faceOptions.isNotEmpty) TextButton(onPressed: () { st.stage = Stage.faces; st.notifyListeners(); }, child: Text(st.target != null ? 'החליפו אדם' : 'סמנו אדם', style: tx(13, w: 700))),
        if (st.target != null) TextButton(onPressed: () => st.pickTarget(null), child: Text('הסירו', style: tx(13, w: 700))),
      ])),
      Expanded(child: ListView(children: [
        for (final y in ys) Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.fromLTRB(0, 10, 0, 8), child: Text('$y', style: tx(24, w: 800))),
          if (st.results[y]!.isEmpty) Text('לא נמצאו התאמות בשנה הזו', style: tx(14, color: kMut)),
          SizedBox(height: 232, child: ListView(scrollDirection: Axis.horizontal, children: [for (int i = 0; i < st.results[y]!.length; i++) _pickCard(st.results[y]![i], y, i)])),
        ]),
      ])),
      if (st.upOk > 0) Padding(padding: const EdgeInsets.only(bottom: 8), child: Panel(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [const Icon(Icons.check_circle_rounded, size: 20, color: kOk), const SizedBox(width: 8), Expanded(child: Text(st.upMsg, style: tx(15, w: 700)))]),
        const SizedBox(height: 6),
        Text('התמונות המקוריות נשמרות בענן פרטי של Google (Cloud Storage) תחת החשבון שלכם. רק אתם רואים אותן, והן נמחקות אוטומטית אחרי 14 יום.', style: tx(13, color: kMut, h: 1.45)),
        const SizedBox(height: 10),
        BrandButton('צפו באלבום באפליקציה', icon: Icons.photo_library_rounded, onTap: () => st.setTab(1)),
      ]))) else if (st.upMsg.isNotEmpty) Text(st.upMsg, style: tx(13, color: kMut)),
      Padding(padding: const EdgeInsets.only(bottom: 6), child: Row(children: [Expanded(flex: 3, child: BrandButton(st.upOk > 0 ? 'העלו שוב' : 'העלו את הנבחרות', icon: Icons.cloud_upload_rounded, onTap: st.busy ? null : st.uploadPicks)), const SizedBox(width: 8), Expanded(flex: 2, child: BrandButton('מחדש', ghost: true, onTap: st.restart))])),
    ]);
  }

  Widget _pickCard(Pick p, int y, int i) => Reveal(i: i, dy: 0.04, child: Padding(padding: const EdgeInsetsDirectional.only(end: 12), child: SizedBox(width: 168, child: Pressable(onTap: () => _why(p, y), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Container(decoration: BoxDecoration(borderRadius: BorderRadius.circular(22), boxShadow: [BoxShadow(color: kInk.withOpacity(0.16), blurRadius: 20, offset: const Offset(0, 10))]), child: ClipRRect(borderRadius: BorderRadius.circular(22), child: Stack(fit: StackFit.expand, children: [
          Image.memory(p.thumb, fit: BoxFit.cover),
          if (p.obj != null) Positioned(top: 8, right: 8, child: Container(padding: const EdgeInsets.all(4), decoration: BoxDecoration(color: kInk.withValues(alpha: 0.6), shape: BoxShape.circle), child: const Icon(Icons.cloud_done_rounded, size: 14, color: kPaper))),
          Positioned(bottom: 8, left: 8, child: ScoreBadge(p.score)),
        ])))),
        const SizedBox(height: 8),
        Text(p.r.caption, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(13.5, w: 600)),
        Text('לחצו לפירוט הציון', style: tx(11.5, color: kMut)),
      ])))));
}
