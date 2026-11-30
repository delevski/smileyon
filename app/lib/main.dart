import 'dart:async';
import 'dart:typed_data';
import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'analyzer.dart';
import 'api.dart';
import 'book.dart';
import 'prompt.dart';

void main() => runApp(const SmileyApp());

enum Stage { login, years, scanning, faces, ranking, results }

class Pick { final Shot s; final RankRow r; final Uint8List thumb; final double score; Pick(this.s, this.r, this.thumb, this.score); String? obj; }

class AppState extends ChangeNotifier {
  Stage stage = Stage.login; String? token; String msg = ''; double prog = 0;
  List<Shot> all = []; Map<int, int> yearCounts = {}; final Set<int> chosenYears = {};
  List<Shot> analyzed = []; List<Shot> faceOptions = []; Uint8List? target;
  final Map<int, List<Pick>> results = {}; String upMsg = ''; bool busy = false; int upOk = 0; int? fYear; int facesSeen = 0; bool usePerson = true; int tab = 0; List<String> album = []; final Map<String, Uint8List> imgs = {}; final Set<String> cart = {}; bool albumBusy = false; String albumMsg = '';

  Future<void> init() async {
    final sp = await SharedPreferences.getInstance(); token = sp.getString('token'); await book.load();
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
  }

  bool pendingScan = false;
  final BookCfg book = BookCfg(); bool pdfBusy = false; String pdfMsg = '';
  Future<void> exportPdf(List<String> objs) async {
    if (pdfBusy) return; pdfBusy = true; pdfMsg = 'מכין PDF, זה יכול לקחת דקה...'; notifyListeners();
    try { final ph = <Uint8List>[for (final o in objs) if (imgs[o] != null) imgs[o]!]; pdfMsg = await exportBookPdf(book, ph); }
    catch (e) { pdfMsg = 'הייצוא נכשל. נסו שוב עם פחות תמונות.'; }
    pdfBusy = false; notifyListeners();
  }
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
    final sample = _sampleOf(120);
    for (int i = 0; i < sample.length; i++) {
      msg = 'מנתח תמונה ${i + 1} מתוך ${sample.length}'; prog = (i + 1) / sample.length; notifyListeners();
      if (pre.contains(sample[i])) continue;
      try { if (await Analyzer.analyze(sample[i])) { analyzed.add(sample[i]); if (sample[i].faces > 0) facesSeen++; } } catch (_) {}
    }
    for (final y in chosenYears) { Analyzer.markDuplicates(analyzed.where((s) => s.year == y).toList()); }
    stage = Stage.ranking; msg = ''; notifyListeners();
    await rank();
  }

  Future<void> pickTarget(Uint8List? t) async { target = t; if (pendingScan) { pendingScan = false; await scanAll(); } else { await rank(); } }

  Future<void> rank() async {
    stage = Stage.ranking; results.clear(); fYear = null; notifyListeners(); int done = 0;
    for (final y in chosenYears.toList()..sort((a, b) => b.compareTo(a))) {
      msg = 'הסוכן בוחר את הטובות ביותר ל-$y'; prog = done / chosenYears.length; notifyListeners(); done++;
      var cands = analyzed.where((s) => s.year == y && !s.dup).toList()..sort((a, b) => b.tech.compareTo(a.tech));
      if (target != null) { final wf = cands.where((s) => s.faces > 0).toList(); if (wf.length >= 3) cands = wf; }
      cands = cands.take(23).toList(); if (cands.isEmpty) continue;
      final thumbs = <Uint8List>[];
      for (final c in cands) { final t = await Analyzer.thumb(c.a, 512, q: 75); thumbs.add(t ?? Uint8List(0)); }
      (int, List<RankRow>) res = (0, <RankRow>[]);
      for (int a = 0; a < 4; a++) { try { res = await Api.rank(thumbs, target, kPromptHe); } catch (_) { res = (0, <RankRow>[]); } if (res.$1 != 429 && res.$1 != 502) break; await Future.delayed(const Duration(seconds: 15)); }
      if (res.$1 != 200) { msg = res.$1 == 429 ? 'מגבלת הסוכן הושגה, נסו שוב בעוד דקה או מחר' : 'שגיאת שרת (${res.$1})'; continue; }
      final picks = <Pick>[];
      for (final r in res.$2) { if (r.i < 0 || r.i >= cands.length) continue; if (target != null && r.match < 40) continue; final sc = target != null ? 0.5 * r.score + 0.5 * r.match : r.score.toDouble(); picks.add(Pick(cands[r.i], r, thumbs[r.i], sc)); }
      picks.sort((a, b) => b.score.compareTo(a.score)); results[y] = picks.take(3).toList();
    }
    stage = Stage.results; prog = 1; notifyListeners();
  }

  Future<void> uploadPicks() async {
    if (token == null) { upMsg = 'להעלאה צריך להתחבר עם Google'; notifyListeners(); return; }
    final list = results.values.expand((e) => e).toList(); int ok = 0, fail = 0; busy = true;
    for (int i = 0; i < list.length; i++) {
      upMsg = 'מעלה ${i + 1} מתוך ${list.length}'; notifyListeners();
      final f = await list[i].s.a.originFile; if (f == null) { fail++; continue; }
      final name = (await list[i].s.a.titleAsync); final o = await Api.upload(f, name.isEmpty ? 'photo.jpg' : name, token!, (_) {});
      if (o != null) { list[i].obj = o; cart.add(o); imgs[o] = list[i].thumb; if (!album.contains(o)) album.insert(0, o); ok++; } else { fail++; }
    }
    upOk = ok; busy = false; upMsg = 'הועלו $ok תמונות' + (fail > 0 ? ', $fail נכשלו' : '') + '. הן ממתינות בענן הפרטי שלכם.'; notifyListeners();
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

class SmileyApp extends StatelessWidget {
  const SmileyApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'SmileyON', debugShowCheckedModeBanner: false, locale: const Locale('he'),
        theme: ThemeData(useMaterial3: true, colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFFF5D8F), secondary: const Color(0xFFFFB703))),
        builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
        home: const Home(),
      );
}

class Home extends StatefulWidget { const Home({super.key}); @override State<Home> createState() => _HomeState(); }
class _HomeState extends State<Home> {
  final st = AppState();
  @override void initState() { super.initState(); st.init(); }
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: st, builder: (c, _) {
        Widget body;
        switch (st.stage) {
          case Stage.login: body = _login(); break;
          case Stage.years: body = _years(); break;
          case Stage.scanning: case Stage.ranking: body = _progress(); break;
          case Stage.faces: body = _faces(); break;
          case Stage.results: body = _results(); break;
        }
        final scanBody = Padding(padding: const EdgeInsets.all(16), child: body);
        final pages = <Widget>[scanBody, _album(), _book(), _cart()];
        return Scaffold(
          appBar: AppBar(title: const Text('SmileyON 😊 v0.6.0 (6)'), actions: [if (st.token != null) TextButton(onPressed: st.logout, child: const Text('יציאה'))]),
          body: SafeArea(child: pages[st.tab]),
          bottomNavigationBar: st.stage == Stage.login ? null : NavigationBar(selectedIndex: st.tab, onDestinationSelected: st.setTab, destinations: [
            const NavigationDestination(icon: Icon(Icons.auto_awesome), label: 'סריקה'),
            const NavigationDestination(icon: Icon(Icons.photo_library), label: 'אלבום'),
            const NavigationDestination(icon: Icon(Icons.menu_book), label: 'ספר'),
            NavigationDestination(icon: Badge(isLabelVisible: st.cart.isNotEmpty, label: Text('${st.cart.length}'), child: const Icon(Icons.shopping_cart)), label: 'עגלה'),
          ]),
        );
      });

  Widget _tile(String o, {bool sel = false, VoidCallback? onTap}) => InkWell(onTap: onTap, child: Stack(fit: StackFit.expand, children: [
        ClipRRect(borderRadius: BorderRadius.circular(12), child: st.imgs[o] != null ? Image.memory(st.imgs[o]!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const ColoredBox(color: Colors.black12, child: Icon(Icons.image_not_supported))) : const ColoredBox(color: Colors.black12, child: Center(child: CircularProgressIndicator(strokeWidth: 2)))),
        if (sel) const Positioned(top: 6, left: 6, child: CircleAvatar(radius: 12, backgroundColor: Colors.pink, child: Icon(Icons.check, size: 16, color: Colors.white))),
      ]));

  Widget _album() => Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(st.album.isEmpty ? 'האלבום שלי' : 'האלבום שלי: ${st.album.length} תמונות', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const Text('התמונות נשמרות בענן פרטי של Google (Cloud Storage), רק אתם רואים אותן, ונמחקות אוטומטית אחרי 14 יום. לחצו על תמונה כדי להוסיף לעגלה / לספר.', style: TextStyle(fontSize: 12)),
        if (st.albumBusy) const LinearProgressIndicator(),
        if (st.albumMsg.isNotEmpty) Padding(padding: const EdgeInsets.all(8), child: Text(st.albumMsg)),
        Expanded(child: GridView.count(crossAxisCount: 3, mainAxisSpacing: 6, crossAxisSpacing: 6, children: [for (final o in st.album) _tile(o, sel: st.cart.contains(o), onTap: () { st.cart.contains(o) ? st.cart.remove(o) : st.cart.add(o); st.notifyListeners(); })])),
        OutlinedButton.icon(onPressed: st.albumBusy ? null : st.loadAlbum, icon: const Icon(Icons.refresh), label: const Text('רענון')),
      ]));

  Widget _coverPreview() {
    final b = st.book;
    return Padding(padding: const EdgeInsets.all(16), child: Center(child: AspectRatio(aspectRatio: b.aspect * 1.05,
        child: DecoratedBox(decoration: BoxDecoration(boxShadow: const [BoxShadow(blurRadius: 10, color: Colors.black38)]),
            child: Row(children: [
              Expanded(flex: 1, child: SizedBox.expand(child: CustomPaint(painter: SpinePainter(b)))),
              Expanded(flex: 20, child: SizedBox.expand(child: CustomPaint(painter: FrontPainter(b)))),
            ])))));
  }

  void _editCover() {
    final b = st.book;
    showModalBottomSheet(context: context, isScrollControlled: true, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: StatefulBuilder(builder: (ctx, set) {
      void upd(VoidCallback f) { f(); b.save(); st.notifyListeners(); set(() {}); }
      return Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 16), child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('עיצוב כריכה', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        TextFormField(initialValue: b.title, decoration: const InputDecoration(labelText: 'כותרת'), onChanged: (v) => upd(() => b.title = v)),
        TextFormField(initialValue: b.subtitle, decoration: const InputDecoration(labelText: 'כותרת משנה'), onChanged: (v) => upd(() => b.subtitle = v)),
        TextFormField(initialValue: b.spine, decoration: const InputDecoration(labelText: 'כיתוב לשדרה (ריק = הכותרת)'), onChanged: (v) => upd(() => b.spine = v)),
        const SizedBox(height: 12),
        const Text('צבעים'),
        const SizedBox(height: 6),
        Wrap(spacing: 10, runSpacing: 10, children: [for (int i = 0; i < kCoverColors.length; i++) GestureDetector(onTap: () => upd(() => b.color = i), child: Container(width: 44, height: 44, decoration: BoxDecoration(color: kCoverColors[i].bg, shape: BoxShape.circle, border: Border.all(color: b.color == i ? Colors.pink : Colors.black26, width: b.color == i ? 3 : 1)), child: Center(child: Text('א', style: TextStyle(color: kCoverColors[i].fg, fontWeight: FontWeight.bold)))))]),
        const SizedBox(height: 12),
        SegmentedButton<int>(segments: const [ButtonSegment(value: 0, label: Text('A4 לאורך')), ButtonSegment(value: 1, label: Text('ריבוע 21x21'))], selected: {b.fmt}, onSelectionChanged: (s) => upd(() => b.fmt = s.first)),
        SwitchListTile(value: b.spineOn, onChanged: (v) => upd(() => b.spineOn = v), title: const Text('כיתוב על השדרה')),
        FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('סיום')),
      ])));
    })));
  }

  Widget _book() {
    final pages = (st.cart.isNotEmpty ? st.cart.toList() : st.album).where((o) => st.imgs[o] != null).toList();
    return Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 0), child: Row(children: [
        Expanded(child: OutlinedButton.icon(onPressed: _editCover, icon: const Icon(Icons.palette), label: const Text('עיצוב כריכה'))),
        const SizedBox(width: 8),
        Expanded(child: FilledButton.icon(onPressed: (pages.isEmpty || st.pdfBusy) ? null : () => st.exportPdf(pages), icon: const Icon(Icons.picture_as_pdf), label: const Text('ייצוא PDF'))),
      ])),
      if (st.pdfBusy) const Padding(padding: EdgeInsets.only(top: 6), child: LinearProgressIndicator()),
      if (st.pdfMsg.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(12, 6, 12, 0), child: Text(st.pdfMsg, style: const TextStyle(fontSize: 12))),
      Padding(padding: const EdgeInsets.all(8), child: Text(pages.isEmpty ? 'הספר ריק. הוסיפו תמונות מהאלבום כדי לדפדף ולייצא.' : 'ספר: כריכה + ${pages.length} עמודים. החליקו לדפדוף', style: const TextStyle(fontWeight: FontWeight.bold))),
      Expanded(child: PageView.builder(itemCount: pages.length + 1, itemBuilder: (c, i) {
        if (i == 0) return _coverPreview();
        final k = i - 1;
        return Padding(padding: const EdgeInsets.all(16), child: Card(elevation: 6, clipBehavior: Clip.antiAlias, child: Column(children: [Expanded(child: Image.memory(st.imgs[pages[k]]!, fit: BoxFit.cover, width: double.infinity)), Padding(padding: const EdgeInsets.all(8), child: Text('עמוד ${k + 1} מתוך ${pages.length}'))])));
      })),
    ]);
  }

  Widget _cart() => Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('עגלה: ${st.cart.length} תמונות', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        if (st.cart.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('העגלה ריקה. בחרו תמונות באלבום.')),
        Expanded(child: GridView.count(crossAxisCount: 3, mainAxisSpacing: 6, crossAxisSpacing: 6, children: [for (final o in st.cart) _tile(o, onTap: () { st.cart.remove(o); st.notifyListeners(); })])),
        const Text('הסרה: לחיצה על תמונה. תשלום והדפסה עוד לא מחוברים, ולכן אין חיוב.', style: TextStyle(fontSize: 12)),
        FilledButton(onPressed: null, child: const Text('המשך להזמנה (בקרוב)')),
      ]));

  Widget _login() => Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('הספר הכי יפה, בלי מאמץ', textAlign: TextAlign.center, style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        const Text('האפליקציה סורקת את הגלריה על המכשיר, מזהה פנים, חדות וכפילויות, מקבצת לפי שנים ובוחרת את הטובות ביותר. רק המועמדות המסוננות נשלחות.', textAlign: TextAlign.center),
        const SizedBox(height: 24),
        FilledButton(onPressed: st.login, child: const Padding(padding: EdgeInsets.all(12), child: Text('התחברות עם Google'))),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: st.skipLogin, child: const Text('המשך בלי התחברות (ללא העלאה)')),
      ]);

  Widget _years() {
    final ys = st.yearCounts.keys.toList()..sort((a, b) => b.compareTo(a));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (st.msg.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(st.msg, style: const TextStyle(color: Colors.red))),
      if (st.busy) const LinearProgressIndicator(),
      Text('נמצאו ${st.all.length} תמונות. בחרו שנים לניתוח (מדגם אחיד של עד 120 תמונות לשנה):', style: const TextStyle(fontSize: 16)),
      Expanded(child: ListView(children: [for (final y in ys) CheckboxListTile(value: st.chosenYears.contains(y), onChanged: (v) { v == true ? st.chosenYears.add(y) : st.chosenYears.remove(y); st.notifyListeners(); }, title: Text('$y'), subtitle: Text('${st.yearCounts[y]} תמונות בגלריה. ינותח מדגם אחיד של עד 120, והסוכן יקבל עד 23 מועמדות'))])),
      SizedBox(height: 44, child: ListView(scrollDirection: Axis.horizontal, children: [
        Padding(padding: const EdgeInsetsDirectional.only(end: 6), child: ActionChip(label: const Text('כל השנים'), onPressed: () { st.chosenYears..clear()..addAll(ys); st.notifyListeners(); })),
        Padding(padding: const EdgeInsetsDirectional.only(end: 6), child: ActionChip(label: const Text('שנה אחרונה'), onPressed: () { st.chosenYears..clear()..addAll(ys.take(1)); st.notifyListeners(); })),
        Padding(padding: const EdgeInsetsDirectional.only(end: 6), child: ActionChip(label: const Text('3 שנים אחרונות'), onPressed: () { st.chosenYears..clear()..addAll(ys.take(3)); st.notifyListeners(); })),
        Padding(padding: const EdgeInsetsDirectional.only(end: 6), child: ActionChip(label: const Text('נקה'), onPressed: () { st.chosenYears.clear(); st.notifyListeners(); })),
      ])),
      SwitchListTile(value: st.usePerson, onChanged: (v) { st.usePerson = v; if (!v) st.target = null; st.notifyListeners(); if (v && st.target == null && st.chosenYears.isNotEmpty && !st.busy) st.discover(); }, title: const Text('סינון לפי אדם'), subtitle: Text(st.usePerson ? (st.target != null ? 'האדם סומן. הסוכן יבחר רק תמונות שלו' : 'קודם בוחרים את הפנים מגלריה של השנים שנבחרו, ואז הסריקה בודקת רק תמונות שלו') : 'כבוי: הסוכן בוחר את התמונות הכי טובות מכולם')),
      if (st.usePerson && st.target == null) OutlinedButton.icon(onPressed: st.chosenYears.isEmpty || st.busy ? null : st.discover, icon: const Icon(Icons.face), label: const Padding(padding: EdgeInsets.all(10), child: Text('בחרו את הפנים'))),
      if (st.usePerson && st.target != null) Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(children: [ClipOval(child: Image.memory(st.target!, width: 40, height: 40, fit: BoxFit.cover)), const SizedBox(width: 8), const Expanded(child: Text('האדם שסימנתם')), TextButton(onPressed: st.busy ? null : st.discover, child: const Text('החליפו'))])),
      FilledButton(onPressed: st.chosenYears.isEmpty || st.busy ? null : st.scan, child: const Padding(padding: EdgeInsets.all(12), child: Text('התחל ניתוח'))),
      if (st.all.isEmpty && !st.busy) TextButton(onPressed: st.loadYears, child: const Text('טען שוב / בקשת הרשאה')),
    ]);
  }

  Widget _progress() {
    final scanning = st.stage == Stage.scanning;
    Widget step(String t, bool done, bool cur) => Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [Icon(done ? Icons.check_circle : (cur ? Icons.autorenew : Icons.radio_button_unchecked), size: 20, color: done ? Colors.green : (cur ? Colors.pink : Colors.grey)), const SizedBox(width: 8), Expanded(child: Text(t))]));
    return Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('הסוכן עובד על המכשיר שלכם', textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
      const SizedBox(height: 12), LinearProgressIndicator(value: st.prog), const SizedBox(height: 12),
      Text(st.msg, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
      if (st.analyzed.isNotEmpty) Text('נותחו ${st.analyzed.length} תמונות, ב-${st.facesSeen} מהן זוהו פנים', textAlign: TextAlign.center),
      const SizedBox(height: 16),
      step('חדות וחשיפה בכל תמונה (על המכשיר)', !scanning, scanning),
      step('כפילויות ותמונות דומות (על המכשיר)', !scanning, scanning),
      step('פנים, חיוך ועיניים פקוחות (ML Kit על המכשיר)', !scanning, scanning),
      step('בחירת הטובות ביותר לכל שנה (סוכן Gemini, רק מועמדות מסוננות)', false, !scanning),
      const SizedBox(height: 12),
      OutlinedButton.icon(onPressed: _showPrompt, icon: const Icon(Icons.psychology), label: const Text('הנחיית הסוכן')),
    ]);
  }

  void _showPrompt() => showDialog(context: context, builder: (c) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(title: const Text('הנחיית הסוכן'), content: SingleChildScrollView(child: Text(kPromptHe)), actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('סגור'))])));

  Widget _faces() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('מי האדם שמחפשים? לחצו על הפנים שלו פעם אחת (נמצאו בתמונות מהשנים שבחרתם). הסריקה המלאה תתמקד בו.', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Expanded(child: GridView.count(crossAxisCount: 3, mainAxisSpacing: 8, crossAxisSpacing: 8, children: [for (final s in st.faceOptions) InkWell(onTap: () => st.pickTarget(s.faceCrop), child: ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.memory(s.faceCrop!, fit: BoxFit.cover)))])),
        OutlinedButton(onPressed: () => st.pickTarget(null), child: const Text('דלגו: בלי סינון לפי אדם')),
      ]);

  Widget _bar(String t, num v, {String? suffix}) => Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [SizedBox(width: 110, child: Text(t)), Expanded(child: LinearProgressIndicator(value: (v / 100).clamp(0.0, 1.0).toDouble(), minHeight: 8)), SizedBox(width: 56, child: Text(suffix ?? '${v.round()}', textAlign: TextAlign.end))]));

  void _why(Pick p, int y) {
    final peers = st.analyzed.where((s) => s.year == y && !identical(s, p.s)).toList();
    int minD = 64; for (final o in peers) { final d = Analyzer.hd(o.hash, p.s.hash); if (d < minD) minD = d; }
    final uniq = peers.isEmpty ? 100 : (minD * 100 / 12).clamp(0, 100);
    final s = p.s; final r = p.r;
    showModalBottomSheet(context: context, isScrollControlled: true, builder: (c) => Directionality(textDirection: TextDirection.rtl, child: SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.memory(p.thumb, width: 90, height: 90, fit: BoxFit.cover)), const SizedBox(width: 12), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('ציון סופי: ${p.score.round()} מתוך 100', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)), Text(r.caption), Text('שנה $y${r.scene.isNotEmpty ? ' · ${r.scene}' : ''}', style: const TextStyle(fontSize: 12, color: Colors.black54))]))]),
      const SizedBox(height: 12),
      const Text('למה נבחרה?', style: TextStyle(fontWeight: FontWeight.bold)),
      Text(r.reason.isNotEmpty ? r.reason : 'הסוכן לא החזיר נימוק לתמונה הזו.'),
      const SizedBox(height: 12),
      const Text('פירוט הציון', style: TextStyle(fontWeight: FontWeight.bold)),
      _bar('ציון הסוכן (Gemini)', r.score),
      if (st.target != null) _bar('התאמה לאדם', r.match),
      _bar('חדות (מכשיר)', s.sharp),
      _bar('חשיפה (מכשיר)', s.expo),
      _bar('חיוך (מכשיר)', s.smile * 100),
      _bar('עיניים פקוחות (מכשיר)', s.eyes * 100),
      _bar('ייחודיות (מכשיר)', uniq),
      Text('פנים שזוהו: ${s.faces} (מכשיר), ${r.faces} (סוכן). חיוך לפי הסוכן: ${r.smile}, עיניים: ${r.eyes}', style: const TextStyle(fontSize: 12)),
      const SizedBox(height: 4),
      Text('הציון הסופי = ${st.target != null ? '50% ציון הסוכן + 50% התאמה לאדם' : 'ציון הסוכן'}. הנתונים מהמכשיר נשלחו לסינון המועמדות בלבד.', style: const TextStyle(fontSize: 12, color: Colors.black54)),
    ])))));
  }

  Widget _results() {
    final allYs = st.results.keys.toList()..sort((a, b) => b.compareTo(a));
    final ys = st.fYear == null ? allYs : allYs.where((y) => y == st.fYear).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (st.msg.isNotEmpty) Text(st.msg, style: const TextStyle(color: Colors.red)),
      SizedBox(height: 44, child: ListView(scrollDirection: Axis.horizontal, children: [
        Padding(padding: const EdgeInsetsDirectional.only(end: 6), child: ChoiceChip(label: const Text('כל השנים'), selected: st.fYear == null, onSelected: (_) { st.fYear = null; st.notifyListeners(); })),
        for (final y in allYs) Padding(padding: const EdgeInsetsDirectional.only(end: 6), child: ChoiceChip(label: Text('$y'), selected: st.fYear == y, onSelected: (_) { st.fYear = y; st.notifyListeners(); })),
      ])),
      Row(children: [
        if (st.target != null) ClipOval(child: Image.memory(st.target!, width: 36, height: 36, fit: BoxFit.cover)),
        const SizedBox(width: 8), Expanded(child: Text(st.target != null ? 'מסוננות לפי האדם שסימנתם' : 'ללא סינון לפי אדם')),
        if (st.faceOptions.isNotEmpty) TextButton(onPressed: () { st.stage = Stage.faces; st.notifyListeners(); }, child: Text(st.target != null ? 'החליפו אדם' : 'סמנו אדם')),
        if (st.target != null) TextButton(onPressed: () => st.pickTarget(null), child: const Text('הסירו')),
      ]),
      Expanded(child: ListView(children: [
        for (final y in ys) Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('$y', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold))),
          if (st.results[y]!.isEmpty) const Text('לא נמצאו התאמות בשנה הזו'),
          SizedBox(height: 210, child: ListView(scrollDirection: Axis.horizontal, children: [for (final p in st.results[y]!) Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: SizedBox(width: 160, child: InkWell(onTap: () => _why(p, y), child: Column(children: [
            Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(12), child: Stack(fit: StackFit.expand, children: [Image.memory(p.thumb, fit: BoxFit.cover), if (p.obj != null) const Positioned(top: 4, right: 4, child: Text('☁')), Positioned(bottom: 6, left: 6, child: CircleAvatar(radius: 20, backgroundColor: Colors.pink, child: Text('${p.score.round()}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))))]))),
            Text(p.r.caption, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
            const Text('לחצו לפירוט הציון', style: TextStyle(fontSize: 11, color: Colors.black54)),
          ]))))])),
        ]),
      ])),
      if (st.upOk > 0) Card(color: const Color(0xFFFFF0F5), child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('✅ ${st.upMsg}', style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        const Text('איפה הן? התמונות המקוריות נשמרות בענן פרטי של Google (Cloud Storage) תחת החשבון שלכם. רק אתם רואים אותן, והן נמחקות אוטומטית אחרי 14 יום. אפשר לצפות בהן בלשונית אלבום כאן באפליקציה.'),
        const SizedBox(height: 8),
        FilledButton.icon(onPressed: () => st.setTab(1), icon: const Icon(Icons.photo_library), label: const Text('צפו באלבום באפליקציה')),
      ]))) else if (st.upMsg.isNotEmpty) Text(st.upMsg),
      Row(children: [Expanded(child: FilledButton(onPressed: st.busy ? null : st.uploadPicks, child: Text(st.upOk > 0 ? 'העלו שוב' : 'העלו את הנבחרות'))), const SizedBox(width: 8), OutlinedButton(onPressed: st.restart, child: const Text('התחילו מחדש'))]),
    ]);
  }
}
