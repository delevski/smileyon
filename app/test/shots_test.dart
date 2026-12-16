// Screenshot harness (renders only, not a device test). Every stage and tab, plus the people screen, the years and results with chosen people (and the scan coverage row), the sign-in sheet, the new-photos row, the reason screen (also with smile and eyes not measured), the cover editor, the layout picker and the prompt sheet, at 390x844 with motion on.
// Demo data, fictional: photos are scenes painted in code, served through a mocked photo_manager channel (no plugin, no network).
// Runs only with --update-goldens: `flutter test --update-goldens test/shots_test.dart`; PNGs land in test/shots/ (git-ignored, never committed). A plain `flutter test` skips it.
import 'dart:io';
import 'dart:math' as m;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smileyon_app/cache.dart';
import 'package:smileyon_app/main.dart';
import 'package:smileyon_app/ui.dart';
import 'demo.dart';

img.ColorRgb8 _c(int v) => img.ColorRgb8((v >> 16) & 255, (v >> 8) & 255, v & 255);
int _mix(int a, int b, double t) { int ch(int s) => (((a >> s) & 255) * (1 - t) + ((b >> s) & 255) * t).round(); return (ch(16) << 16) | (ch(8) << 8) | ch(0); }
void _grad(img.Image im, int y0, int y1, int a, int b) { for (int y = y0; y < y1; y++) { final c = _c(_mix(a, b, (y - y0) / (y1 - y0))); for (int x = 0; x < im.width; x++) { im.setPixel(x, y, c); } } }
void _band(img.Image im, double Function(int x) top, int col, {int? to}) { for (int x = 0; x < im.width; x++) { final t = top(x).round().clamp(0, im.height); for (int y = t; y < im.height; y++) { im.setPixel(x, y, _c(to == null ? col : _mix(col, to, (y - t) / (im.height - t + 1)))); } } }
void _person(img.Image im, int x, int base, int h, int col) { final r = (h * 0.13).round(); img.fillCircle(im, x: x, y: base - h + r, radius: r, color: _c(col)); img.fillRect(im, x1: x - (h * 0.17).round(), y1: base - h + 2 * r, x2: x + (h * 0.17).round(), y2: base, color: _c(col), radius: (h * 0.1).round()); }

/// Painted scene [k] (fictional demo photo): beach, picnic, sunset, birthday, forest, lake.
Uint8List scene(int k, {int w = 540, int h = 720}) {
  final im = img.Image(width: w, height: h); final hz = (h * 0.55).round();
  switch (k % 6) {
    case 0: _grad(im, 0, hz, 0x6FB7E8, 0xF8D9B0); img.fillCircle(im, x: (w * .72).round(), y: (h * .28).round(), radius: (w * .09).round(), color: _c(0xFFF1C9));
      _band(im, (x) => hz.toDouble(), 0x2C7DA0, to: 0x1E5F7A); _band(im, (x) => h * .74 + 12 * m.sin(x / 40), 0xE9C893, to: 0xD9AE6E);
      _person(im, (w * .38).round(), (h * .9).round(), (h * .34).round(), 0x3A2A20); _person(im, (w * .58).round(), (h * .92).round(), (h * .24).round(), 0x5A3826); break;
    case 1: _grad(im, 0, hz, 0xA9D6F5, 0xE8F4FB); _band(im, (x) => hz - 30 + 40 * m.sin(x / 90), 0x7FB069, to: 0x4E8A3E);
      for (final t in [[.18, .42, 60], [.84, .38, 74]]) { img.fillRect(im, x1: (w * (t[0] as double)).round() - 6, y1: (h * (t[1] as double)).round(), x2: (w * (t[0] as double)).round() + 6, y2: (h * .62).round(), color: _c(0x5B3A26)); img.fillCircle(im, x: (w * (t[0] as double)).round(), y: (h * (t[1] as double)).round(), radius: t[2] as int, color: _c(0x3F7A3A)); }
      img.fillRect(im, x1: (w * .2).round(), y1: (h * .78).round(), x2: (w * .8).round(), y2: (h * .86).round(), color: _c(0xD9724B), radius: 8);
      _person(im, (w * .4).round(), (h * .8).round(), (h * .3).round(), 0x2E3B55); _person(im, (w * .62).round(), (h * .82).round(), (h * .22).round(), 0xB5555B); break;
    case 2: _grad(im, 0, hz, 0xF6A04D, 0x8E4A7A); img.fillCircle(im, x: (w * .5).round(), y: hz - 10, radius: (w * .16).round(), color: _c(0xFFD27A));
      _band(im, (x) => hz.toDouble(), 0x3B2747, to: 0x1B1520); _person(im, (w * .3).round(), (h * .95).round(), (h * .42).round(), 0x140E16); _person(im, (w * .44).round(), (h * .95).round(), (h * .36).round(), 0x140E16); break;
    case 3: _grad(im, 0, h, 0xF3D6B0, 0xC98E5E); img.fillRect(im, x1: 0, y1: (h * .66).round(), x2: w, y2: h, color: _c(0x7A4B2E));
      img.fillRect(im, x1: (w * .32).round(), y1: (h * .5).round(), x2: (w * .68).round(), y2: (h * .66).round(), color: _c(0xFFF4E2), radius: 10); img.fillRect(im, x1: (w * .32).round(), y1: (h * .56).round(), x2: (w * .68).round(), y2: (h * .6).round(), color: _c(0xE07A8B));
      for (int i = 0; i < 5; i++) { final x = (w * (.38 + i * .06)).round(); img.fillRect(im, x1: x - 3, y1: (h * .43).round(), x2: x + 3, y2: (h * .5).round(), color: _c(0x6B7FD7)); img.fillCircle(im, x: x, y: (h * .42).round(), radius: 6, color: _c(0xFFC23D)); }
      _person(im, (w * .18).round(), (h * .7).round(), (h * .38).round(), 0x4F3A2E); _person(im, (w * .84).round(), (h * .72).round(), (h * .33).round(), 0x2F4858); break;
    case 4: _grad(im, 0, h, 0xCFE3C8, 0x5C8A5A); for (int i = 0; i < 9; i++) { final x = (w * (i / 8)).round(); img.fillRect(im, x1: x - 9, y1: 0, x2: x + 9, y2: h, color: _c(i.isEven ? 0x3D5A3A : 0x4E6E47)); }
      _band(im, (x) => h * .8 + 8 * m.sin(x / 30), 0x6B5A3A, to: 0x4A3D28); _person(im, (w * .5).round(), (h * .86).round(), (h * .4).round(), 0xC9473A); break;
    default: _grad(im, 0, hz, 0x9FD3E6, 0xDDF1F7); _band(im, (x) => hz.toDouble(), 0x4F9D9A, to: 0x2E7A78); img.fillRect(im, x1: 0, y1: (h * .5).round(), x2: (w * .3).round(), y2: (h * .6).round(), color: _c(0xEDEDED));
      _person(im, (w * .55).round(), (h * .62).round(), (h * .3).round(), 0xE9A23B); _person(im, (w * .75).round(), (h * .8).round(), (h * .26).round(), 0x3E7CB1); break;
  }
  return Uint8List.fromList(img.encodeJpg(im, quality: 88));
}

/// Which painted scene each demo asset id shows, so a hero or year cover loaded through the mocked channel matches its thumbnail.
final _sceneOf = <String, int>{};

/// Demo state at [s]/[tab] with painted photos: the picks, the face options, a larger album (18, one still missing) and a cart of 5.
DemoState painted(Stage s, {int tab = 0}) {
  final st = demo(s, tab: tab); int k = 0;
  for (final y in st.results.keys) { st.results[y] = [for (final p in st.results[y]!) Pick(p.s, p.r, scene(_sceneOf[p.s.a.id] = k++, w: 300, h: 400), p.score)]; }
  for (int i = 0; i < st.all.length; i++) { _sceneOf[st.all[i].a.id] = i; st.all[i].thumb = scene(i, w: 120, h: 160); st.all[i].faceCrop = scene(i + 1, w: 80, h: 80); }
  st.album = [for (int i = 0; i < 18; i++) 'demo/photo_$i.jpg']; st.imgs.clear();
  for (int i = 0; i < 18; i++) { if (i != 4) st.imgs[st.album[i]] = scene(i, w: 180, h: 180); }
  st.cart..clear()..addAll([st.album[0], st.album[2], st.album[5], st.album[7], st.album[9]]);
  return st;
}

/// Two demo people chosen and the filter on.
DemoState _chosen(DemoState st) { final ps = st.people.shown(); st.people..on = true..choose({ps[0].id, ps[2].id}); st.picksFiltered = true; return st; }

void main() {
  const ch = MethodChannel('com.fluttercandies/photo_manager');
  final big = <int, Uint8List>{};
  setUpAll(() async {
    await loadFonts(); final b = File('${Platform.environment['HOME']}/development/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf').readAsBytesSync();
    await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(b)))).load();
    for (int k = 0; k < 6; k++) { big[k] = scene(k, w: 900, h: 1200); }
  });

  Future<void> precache(WidgetTester t) => t.runAsync(() async { for (final e in find.byType(Image).evaluate().toList()) { await precacheImage((e.widget as Image).image, e); } });
  // Motion on: let entries, transitions and channel loads finish (decoding runs outside fake time), then 2s more.
  Future<void> settle(WidgetTester t) async { for (int i = 0; i < 3; i++) { await t.pump(const Duration(milliseconds: 700)); await precache(t); } await t.pump(const Duration(seconds: 2)); }
  /// Opens [st] on a 390x844 phone with motion on, runs [act], and writes shots/[n].png. [from] pumps that state first (year covers only load on the years stage) and then switches to [st]'s stage.
  Future<void> shot(WidgetTester t, String n, DemoState st, {Future<void> Function()? act, Stage? from}) async {
    debugDisableShadows = false; phoneView(t);
    final mm = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    mm.setMockMethodCallHandler(ch, (c) async => c.method == 'getThumb' ? big[(_sceneOf[(c.arguments as Map)['id']] ?? 0) % 6] : null);
    final to = st.stage, msg = st.msg; if (from != null) st..stage = from..msg = '';
    await t.pumpWidget(host(st)); await settle(t);
    if (from != null) { st..stage = to..msg = msg..notifyListeners(); await settle(t); }
    if (act != null) { await act(); await settle(t); }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$n.png'));
    await t.pumpWidget(const SizedBox()); mm.setMockMethodCallHandler(ch, null); debugDisableShadows = true;
  }
  void s(String n, DemoState Function() st, {Future<void> Function(WidgetTester t)? act, Stage? from}) =>
      testWidgets('shot $n', (t) => shot(t, n, st(), act: act == null ? null : () => act(t), from: from), skip: !autoUpdateGoldenFiles);

  s('01_login', () => painted(Stage.login));
  s('02_years', () => painted(Stage.years));
  s('03_scanning', () => painted(Stage.scanning)..msg = 'מנתח תמונה 137 מתוך 326', from: Stage.years);
  s('03a_scanning_job', () => painted(Stage.scanning)..job = ScanJob(m: 'all', y: [2024], f: false, n: 5200, d: 1768, t: 1)..eta = 'נשארו בערך 48 דקות'..msg = '', from: Stage.years);
  s('03b_scanning_paused', () => painted(Stage.scanning)..job = ScanJob(m: 'all', y: [2024], f: false, n: 5200, d: 1768, t: 1)..paused = true..msg = '', from: Stage.years);
  s('02c_years_leftover', () => painted(Stage.years)..job = ScanJob(m: 'all', y: [2024], f: false, n: 5200, d: 1768, st: 'pause', t: 1));
  s('04_people', () => painted(Stage.faces), act: (t) async { await t.tap(find.byKey(const ValueKey('person-0'))); await t.tap(find.byKey(const ValueKey('person-2'))); });
  s('05_ranking', () => painted(Stage.ranking)..msg = 'הסוכן בוחר את הטובות ביותר ל-2024', from: Stage.years);
  s('06_prompt_sheet', () => painted(Stage.scanning), act: (t) async { await t.tap(find.text('הנחיית הסוכן')); });
  s('07_results', () => painted(Stage.results));
  s('07a_results_people', () => _chosen(painted(Stage.results)..demoScanned = 240..demoTotal = 1459));
  s('08_results_2023', () => painted(Stage.results), act: (t) async { await t.drag(find.byKey(const ValueKey('hero-2024')), const Offset(0, -560)); });
  s('09_why', () => painted(Stage.results)..results[2024]!.first.s.dw = 2731..results[2024]!.first.s.dh = 2048, act: (t) async { await t.tap(find.descendant(of: find.byType(ScoreBadge).first, matching: find.byType(Text))); });
  s('10_album', () => painted(Stage.results, tab: 1));
  s('11_book', () => painted(Stage.results, tab: 2));
  // Book page with a caption layout: the photo fills its slot, the pencil sits by the caption; then the caption editor.
  DemoState capBook() { final st = painted(Stage.results, tab: 2); for (int i = 0; i < 2; i++) { st.results[2024]![i].obj = st.album[i]; } st.book.pageLayouts = ['pp-02-photo-cap-bottom', 'pp-02-photo-cap-bottom']; return st; }
  s('11a_book_caption', capBook, act: (t) async { await t.drag(find.byType(PageView), const Offset(320, 0)); });
  s('11b_caption_sheet', capBook, act: (t) async { await t.drag(find.byType(PageView), const Offset(320, 0)); await settle(t); await t.tap(find.byKey(const ValueKey('cap-edit-0'))); });
  s('12_cover_editor', () => painted(Stage.results, tab: 2), act: (t) async { await t.tap(find.text('עיצוב כריכה')); });
  s('13_layout_picker', () => painted(Stage.results, tab: 2), act: (t) async { await t.drag(find.byType(PageView), const Offset(320, 0)); for (int i = 0; i < 40; i++) { await t.pump(const Duration(milliseconds: 100)); } await t.tap(find.text('סידור עמוד').hitTestable().first); });
  s('14_cart', () => painted(Stage.results, tab: 3));
  s('15_signin_sheet', () => painted(Stage.results)..token = null, act: (t) async { await t.tap(find.text('העלו את הנבחרות')); });
  s('16_results_new_photos', () => painted(Stage.results)..newCount = 7);
  s('02b_years_people_choose', () => painted(Stage.years)..people.on = true, act: (t) async { await t.drag(find.text('תמונות לשנה:'), const Offset(0, -300)); });
  s('02a_years_people', () => _chosen(painted(Stage.years)), act: (t) async { await t.drag(find.text('תמונות לשנה:'), const Offset(0, -300)); });
  s('18_why_detect_failed', () => painted(Stage.results)..results[2024]!.first.s.smile = null..results[2024]!.first.s.eyes = null..results[2024]!.first.s.dw = 2731..results[2024]!.first.s.dh = 2048
      ..results[2024]!.first.s.detErr = 'PlatformException: PlatformException(FaceDetectorError, demo error text (fictional), null, null)', act: (t) async { await t.tap(find.descendant(of: find.byType(ScoreBadge).first, matching: find.byType(Text))); for (int i = 0; i < 10; i++) { await t.pump(const Duration(milliseconds: 100)); } await t.drag(find.text('למה נבחרה?'), const Offset(0, -600)); for (int i = 0; i < 10; i++) { await t.pump(const Duration(milliseconds: 100)); } });
  s('19_results_detect_failed', () => painted(Stage.results)..msg = 'זיהוי הפנים נכשל ב-37 תמונות');
  s('17_why_not_measured', () => painted(Stage.results)..results[2024]!.first.s.smile = null..results[2024]!.first.s.eyes = null, act: (t) async { await t.tap(find.descendant(of: find.byType(ScoreBadge).first, matching: find.byType(Text))); });
}
