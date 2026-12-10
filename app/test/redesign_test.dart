import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:photo_manager/photo_manager.dart' show AssetEntity;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smileyon_app/analyzer.dart';
import 'package:smileyon_app/api.dart';
import 'package:smileyon_app/book.dart';
import 'package:smileyon_app/cache.dart';
import 'package:smileyon_app/layouts_data.dart';
import 'package:smileyon_app/main.dart';
import 'package:smileyon_app/pages.dart';
import 'package:smileyon_app/people.dart';
import 'package:smileyon_app/prompt.dart';
import 'package:smileyon_app/score.dart';
import 'package:smileyon_app/ui.dart';
import 'demo.dart';

// The first rail card's score pill. Tapped through its text: ScoreBadge's root is a RenderTransform, which is never in the hit path itself.
Finder badge() => find.descendant(of: find.byType(ScoreBadge).first, matching: find.byType(Text));

void main() {
  setUpAll(loadFonts);

  testWidgets('every stage builds in the new system', (t) async {
    for (final s in Stage.values) { await t.pumpWidget(host(demo(s), reduce: true)); await t.pumpAndSettle(); expect(t.takeException(), isNull); }
  });

  testWidgets('no emoji and no old palette in the tree', (t) async {
    final emoji = RegExp(r'[\u{1F300}-\u{1FAFF}☁✅]', unicode: true);
    for (final s in Stage.values) {
      await t.pumpWidget(host(demo(s), reduce: true)); await t.pumpAndSettle();
      for (final w in t.widgetList<Text>(find.byType(Text))) { expect(emoji.hasMatch(w.data ?? ''), isFalse, reason: w.data); }
    }
  });

  testWidgets('every tab builds in the new system', (t) async {
    for (int tab = 1; tab < 4; tab++) { await t.pumpWidget(host(demo(Stage.results, tab: tab), reduce: true)); await t.pumpAndSettle(); expect(t.takeException(), isNull); }
  });

  testWidgets('header shows the new version label', (t) async {
    await t.pumpWidget(host(demo(Stage.years), reduce: true)); await t.pumpAndSettle();
    expect(find.text('v0.11.2 (16)'), findsOneWidget);
  });

  testWidgets('StoryBars fills earlier bars and the active one to value', (t) async {
    await t.pumpWidget(const Directionality(textDirection: TextDirection.rtl, child: Center(child: SizedBox(width: 300, child: StoryBars(count: 2, active: 1, value: .5)))));
    final f = t.widgetList<FractionallySizedBox>(find.byType(FractionallySizedBox)).map((w) => w.widthFactor).toList();
    expect(f, [1.0, 0.5]);
  });

  test('darkFor follows the spec', () {
    expect(darkFor(Stage.login, 0), isFalse); expect(darkFor(Stage.results, 0), isTrue);
    expect(darkFor(Stage.results, 1), isTrue); expect(darkFor(Stage.results, 2), isFalse); expect(darkFor(Stage.results, 3), isFalse);
  });

  testWidgets('nav switches tabs through setTab and hides on login', (t) async {
    phoneView(t); final st = demo(Stage.results); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(find.text('אלבום')); await t.pumpAndSettle(); expect(st.tab, 1);
    await t.tap(find.text('ספר')); await t.pumpAndSettle(); expect(st.tab, 2);
    await t.pumpWidget(host(demo(Stage.login), reduce: true)); await t.pumpAndSettle(); expect(find.byType(GlassNav), findsNothing);
  });

  testWidgets('logout is wired', (t) async {
    final st = demo(Stage.years)..token = 'x'; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(find.text('יציאה')); expect(st.calls, contains('logout'));
  });

  testWidgets('shell surface follows darkFor across stages and tabs', (t) async {
    phoneView(t); final st = demo(Stage.results); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    bool dark() => t.widget<Surface>(find.byType(Surface).first).dark;
    expect(dark(), isTrue); st.setTab(2); await t.pumpAndSettle(); expect(dark(), isFalse);
    st.setTab(3); await t.pumpAndSettle(); expect(dark(), isFalse); st.setTab(1); await t.pumpAndSettle(); expect(dark(), isTrue);
    await t.pumpWidget(host(demo(Stage.login), reduce: true)); await t.pumpAndSettle(); expect(dark(), isFalse);
  });

  testWidgets('stage switch animates both stages for 400ms, then settles cleanly', (t) async {
    phoneView(t); final st = demo(Stage.years); await t.pumpWidget(host(st)); await t.pumpAndSettle();
    st.stage = Stage.faces; st.setTab(0); await t.pump(); await t.pump(const Duration(milliseconds: 200));
    expect(find.text('בחרו שנים'), findsOneWidget); expect(find.text('מי יהיה באלבום?'), findsOneWidget);
    await t.pumpAndSettle(); expect(find.text('בחרו שנים'), findsNothing); expect(t.takeException(), isNull);
  });

  testWidgets('first screen: start without Google, or sign in to an existing account', (t) async {
    phoneView(t); final st = demo(Stage.login); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.textContaining('המשך בלי התחברות'), findsNothing);
    await t.tap(find.text('בואו נתחיל')); expect(st.calls, ['start']);
    await t.tap(find.text('כבר יש לי חשבון, התחברות עם Google')); expect(st.calls, ['start', 'login']);
  });

  // ---- Google sign-in only when it is needed.
  testWidgets('upload without a token opens the sign-in sheet; its button signs in for the upload and closes it', (t) async {
    phoneView(t); final st = demo(Stage.results)..token = null; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(find.text('העלו את הנבחרות')); await t.pumpAndSettle();
    expect(find.text('כדי לשמור את הנבחרות בענן הפרטי שלכם צריך להתחבר עם Google'), findsOneWidget); expect(st.calls, isNot(contains('uploadPicks')));
    await t.tap(find.widgetWithText(BrandButton, 'התחברות עם Google')); await t.pumpAndSettle();
    expect(st.calls, ['loginForUpload']); expect(find.text('כדי לשמור את הנבחרות בענן הפרטי שלכם צריך להתחבר עם Google'), findsNothing);
  });

  testWidgets('upload with a token uploads and shows no sheet', (t) async {
    phoneView(t); final st = demo(Stage.results); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(find.text('העלו את הנבחרות')); await t.pumpAndSettle();
    expect(st.calls, ['uploadPicks']); expect(find.text('כדי לשמור את הנבחרות בענן הפרטי שלכם צריך להתחבר עם Google'), findsNothing);
  });

  testWidgets('album, book and cart signed out: empty art, the existing text and a sign-in button; the album asks no server', (t) async {
    phoneView(t);
    for (final (tab, txt) in const [(1, 'עוד אין תמונות'), (2, 'הספר ריק'), (3, 'העגלה ריקה')]) {
      final st = demo(Stage.results, tab: tab)..token = null; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
      expect(find.byType(EmptyArt), findsOneWidget, reason: 'tab $tab'); expect(find.text(txt), findsOneWidget, reason: 'tab $tab');
      await t.tap(find.widgetWithText(BrandButton, 'התחברות עם Google')); expect(st.calls, ['login'], reason: 'tab $tab');
    }
    final st = demo(Stage.results)..token = null..album = []; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(find.text('אלבום')); await t.pumpAndSettle(); expect(st.tab, 1); expect(st.calls, isNot(contains('loadAlbum')));
    st.token = 'demo-token'; await t.tap(find.text('ספר')); await t.pumpAndSettle(); expect(st.calls, contains('loadAlbum'));
  });

  for (final scale in const [1.0, 1.3]) {
    testWidgets('signed out: the sheet and the three tabs do not overflow at 320x568 x$scale', (t) async {
      const sz = Size(320, 568); phoneView(t, size: sz);
      for (final tab in [1, 2, 3]) { await t.pumpWidget(host(demo(Stage.results, tab: tab)..token = null, size: sz, textScale: scale, reduce: true)); await t.pumpAndSettle(); expect(t.takeException(), isNull, reason: 'tab $tab'); }
      await t.pumpWidget(host(demo(Stage.results)..token = null, size: sz, textScale: scale, reduce: true)); await t.pumpAndSettle();
      await t.tap(find.text('העלו את הנבחרות')); await t.pumpAndSettle(); expect(t.takeException(), isNull, reason: 'sheet');
      expect(find.widgetWithText(BrandButton, 'התחברות עם Google'), findsOneWidget);
    });
  }

  // Real AppState (not DemoState) with plugin-free overrides: sign-in return, pending upload and logout.
  testWidgets('returning from sign-in keeps the results, stage and tab; a pending upload goes on', (t) async {
    SharedPreferences.setMockInitialValues({'upPending': true});
    final st = _Signin(); final d = demo(Stage.results); st..stage = Stage.results..tab = 2..all = d.all; st.results.addAll(d.results);
    await st.onLink(Uri.parse('smileyon://auth?t=demo-token'));
    final sp = await SharedPreferences.getInstance();
    expect(st.token, 'demo-token'); expect(st.welcomed, isTrue); expect(sp.getString('token'), 'demo-token'); expect(sp.getBool('welcomed'), isTrue); expect(sp.getBool('upPending'), isNull);
    expect(st.stage, Stage.results); expect(st.tab, 2); expect(st.results.length, 2); expect(st.calls, ['uploadPicks'], reason: 'the upload ran: no album load racing it');
  });

  testWidgets('returning from sign-in on the first screen goes to the years and loads the gallery once; no upload without a pending flag', (t) async {
    SharedPreferences.setMockInitialValues({});
    final st = _Signin(); await st.onLink(Uri.parse('smileyon://auth?t=demo-token'));
    expect(st.stage, Stage.years); expect(st.calls, ['loadYears']);
    st.all = demo(Stage.years).all; await st.onLink(Uri.parse('smileyon://auth?t=demo-token')); expect(st.calls, ['loadYears'], reason: 'the gallery is loaded: no second load');
    await st.onLink(Uri.parse('other://auth?t=x')); expect(st.token, 'demo-token');
  });

  testWidgets('logout keeps the stage and the results, drops the account data', (t) async {
    SharedPreferences.setMockInitialValues({'token': 'demo-token', 'welcomed': true});
    final st = _Signin(); final d = demo(Stage.results); st..stage = Stage.results..token = 'demo-token'..album = d.album..upMsg = 'הועלו 6 תמונות (הדגמה)'..upOk = 6; st.imgs.addAll(d.imgs); st.cart.addAll(d.cart); st.results.addAll(d.results);
    await st.logout(); final sp = await SharedPreferences.getInstance();
    expect(st.token, isNull); expect(sp.getString('token'), isNull); expect(sp.getBool('welcomed'), isTrue);
    expect(st.stage, Stage.results); expect(st.results.length, 2); expect([st.album, st.imgs, st.cart], [isEmpty, isEmpty, isEmpty]); expect(st.upMsg, ''); expect(st.upOk, 0);
  });

  testWidgets('start remembers the first screen and goes on like before; loginForUpload marks the upload pending first', (t) async {
    SharedPreferences.setMockInitialValues({});
    final st = _Signin(); await st.start(); final sp = await SharedPreferences.getInstance();
    expect(st.welcomed, isTrue); expect(sp.getBool('welcomed'), isTrue); expect(st.stage, Stage.years); expect(st.calls, ['loadYears']);
    await st.loginForUpload(); expect(sp.getBool('upPending'), isTrue); expect(st.calls, ['loadYears', 'openSignin']);
    await st.login(); expect(sp.getBool('upPending'), isNull, reason: 'a plain sign-in drops a stale pending upload'); expect(st.calls, ['loadYears', 'openSignin', 'openSignin']);
  });

  testWidgets('init: a failing step before the stage decision still ends ready, on the first screen or the years', (t) async {
    SharedPreferences.setMockInitialValues({});
    final a = _Failing(); await a.init();
    expect(a.ready, isTrue); expect(a.stage, Stage.login); expect(a.calls, isEmpty);
    final b = _Failing(welcomedFirst: true); await b.init();
    expect(b.ready, isTrue); expect(b.stage, Stage.years); expect(b.calls, ['loadYears']);
  });

  testWidgets('a double tap on start loads the years once', (t) async {
    SharedPreferences.setMockInitialValues({});
    final st = _Signin(); await Future.wait([st.start(), st.start()]);
    expect(st.stage, Stage.years); expect(st.calls, ['loadYears']);
  });

  testWidgets('until init has decided the first stage only the wordmark shows, nothing to tap', (t) async {
    phoneView(t); final st = demo(Stage.login)..ready = false; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.byType(Wordmark), findsOneWidget); expect(find.byType(BrandButton), findsNothing); expect(find.text('בואו נתחיל'), findsNothing);
    st..ready = true..notifyListeners(); await t.pumpAndSettle(); expect(find.text('בואו נתחיל'), findsOneWidget);
  });

  testWidgets('a stale pending upload (browser closed without signing in) never fires on a later plain sign-in from a tab', (t) async {
    SharedPreferences.setMockInitialValues({});
    final st = _Signin(); final d = demo(Stage.results); st..stage = Stage.results..tab = 1..all = d.all; st.results.addAll(d.results);
    await st.loginForUpload(); // the user closes the browser without signing in: no link comes back
    await st.login(); await st.onLink(Uri.parse('smileyon://auth?t=demo-token')); // later: the sign-in button of the album tab
    expect(st.calls, ['openSignin', 'openSignin', 'loadAlbum']); expect((await SharedPreferences.getInstance()).getBool('upPending'), isNull);
  });

  testWidgets('login collage is painted, drifts, and holds still under reduced motion', (t) async {
    phoneView(t); await t.pumpWidget(host(demo(Stage.login), reduce: true)); await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('scene')), findsAtLeastNWidgets(3)); expect(t.hasRunningAnimations, isFalse);
    await t.pumpWidget(host(demo(Stage.login))); await t.pump(const Duration(seconds: 1)); expect(t.hasRunningAnimations, isTrue);
  });

  testWidgets('years: rows toggle, quick chips and actions are wired', (t) async {
    phoneView(t); final st = demo(Stage.years); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(find.text('2022')); await t.pump(); expect(st.chosenYears, contains(2022));
    await t.tap(find.text('2024')); await t.pump(); expect(st.chosenYears, isNot(contains(2024)));
    await t.tap(find.text('כל השנים')); await t.pump(); expect(st.chosenYears, {2024, 2023, 2022});
    await t.tap(find.text('נקה')); await t.pump(); expect(st.chosenYears, isEmpty);
    await t.ensureVisible(find.text('6')); await t.pumpAndSettle(); await t.tap(find.text('6')); expect(st.picksPerYear, 6);
    await t.ensureVisible(find.text('סריקה אוטומטית של כל הגלריה')); await t.tap(find.text('סריקה אוטומטית של כל הגלריה')); expect(st.calls, contains('autoRun'));
  });

  testWidgets('years: selected rows get the sun outline, the row numerals are white', (t) async {
    phoneView(t); final st = demo(Stage.years); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    Border? line(int y) => (t.widget<AnimatedContainer>(find.byKey(ValueKey('row-$y'))).decoration as BoxDecoration).border as Border?;
    expect(line(2024)!.top.color, kSun); expect(line(2022)!.top.color, isNot(kSun));
    expect(t.widget<Text>(find.text('2022')).style!.color, kPaper);
  });

  testWidgets('years: a cover that fails to load shows a colour surface', (t) async {
    phoneView(t); final st = demo(Stage.years); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(t.takeException(), isNull); expect(find.text('2024'), findsOneWidget);
    expect(t.widget<ColoredBox>(find.byKey(const ValueKey('cover-2024'))).color, kSun2);
  });

  testWidgets('years: the people toggle keeps its conditions', (t) async {
    phoneView(t); final st = demo(Stage.years); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.text('החליפו'), findsNothing); expect(find.text('כבוי: נבחרות הטובות ביותר מכולם'), findsOneWidget);
    await t.drag(find.text('2023'), const Offset(0, -600)); await t.pumpAndSettle();
    await t.tap(find.byType(Switch)); await t.pumpAndSettle(); expect(st.calls, contains('setUsePeople')); expect(st.usePeople, isTrue);
    st.people.choose({st.people.shown().first.id}); st.notifyListeners(); await t.pumpAndSettle();
    await t.tap(find.text('החליפו')); expect(st.calls, contains('openPeople'));
    st..stage = Stage.years..peopleReady = false..notifyListeners(); await t.pumpAndSettle();
    expect(find.text('זיהוי אנשים לא זמין במכשיר הזה'), findsOneWidget); expect(t.widget<Switch>(find.byType(Switch)).onChanged, isNull); expect(t.widget<Switch>(find.byType(Switch)).value, isFalse);
    await t.tap(find.text('התחל ניתוח ידני')); expect(st.calls, contains('scan'));
    st..all = []..notifyListeners(); await t.pumpAndSettle(); await t.tap(find.text('טען שוב / בקשת הרשאה')); expect(st.calls, contains('loadYears'));
  });

  testWidgets('scanning shows real two-phase bars, percent, msg and steps', (t) async {
    phoneView(t); final st = demo(Stage.scanning); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    final b = t.widget<StoryBars>(find.byType(StoryBars)); expect([b.count, b.active, b.value], [2, 0, 0.42]);
    expect(find.text('42%'), findsOneWidget); expect(find.text('מנתח 2024'), findsOneWidget);
    expect(find.text('חדות וחשיפה בכל תמונה (על המכשיר)'), findsOneWidget);
    await t.tap(find.text('הנחיית הסוכן')); await t.pumpAndSettle(); expect(find.text('סגור'), findsOneWidget);
  });

  testWidgets('ranking activates the second bar', (t) async {
    phoneView(t); await t.pumpWidget(host(demo(Stage.ranking), reduce: true)); await t.pumpAndSettle();
    expect(t.widget<StoryBars>(find.byType(StoryBars)).active, 1);
  });

  testWidgets('no ticker runs while scanning', (t) async {
    phoneView(t); await t.pumpWidget(host(demo(Stage.scanning))); await t.pump(const Duration(seconds: 3)); expect(t.hasRunningAnimations, isFalse);
  });

  testWidgets('progress runs edge to edge under the header', (t) async {
    phoneView(t); await t.pumpWidget(host(demo(Stage.scanning), reduce: true)); await t.pumpAndSettle();
    expect(t.getTopLeft(find.byKey(const ValueKey('prog-bg'))), Offset.zero); expect(t.getSize(find.byKey(const ValueKey('prog-bg'))), const Size(390, 844));
  });

  testWidgets('progress shows the loaded year covers and cross-fades them; still under reduced motion', (t) async {
    phoneView(t); const ch = MethodChannel('com.fluttercandies/photo_manager'); final mm = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    mm.setMockMethodCallHandler(ch, (c) async => c.method == 'getThumb' ? demoPng(7, w: 120, h: 160) : null); addTearDown(() => mm.setMockMethodCallHandler(ch, null));
    for (final rm in [false, true]) {
      final st = demo(Stage.years); await t.pumpWidget(host(st, reduce: rm)); await t.pumpAndSettle();
      st..stage = Stage.scanning..notifyListeners(); await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('bg-2024')), findsOneWidget);
      await t.pump(const Duration(seconds: 4)); await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('bg-2023')), rm ? findsNothing : findsOneWidget); expect(find.byKey(const ValueKey('bg-2024')), rm ? findsOneWidget : findsNothing);
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('covers stop loading once a scan starts', (t) async {
    phoneView(t); const ch = MethodChannel('com.fluttercandies/photo_manager'); final mm = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger; int n = 0;
    mm.setMockMethodCallHandler(ch, (c) async { if (c.method != 'getThumb') return null; n++; await Future.delayed(const Duration(milliseconds: 300)); return demoPng(7); }); addTearDown(() => mm.setMockMethodCallHandler(ch, null));
    final st = demo(Stage.years); await t.pumpWidget(host(st, reduce: true)); await t.pump(); await t.pump(const Duration(milliseconds: 50));
    expect(n, 1); st..stage = Stage.scanning..notifyListeners(); final at = n;
    await t.pump(const Duration(seconds: 2)); await t.pumpAndSettle(); expect(n, at);
    await t.pumpWidget(const SizedBox());
  });

  // ---- People screen and people rows (demo people: 87, 54, 31, 12 photos shown, the one in 4 hidden; nobody chosen).
  Finder cell(int i) => find.byKey(ValueKey('person-$i'));
  BrandButton btn(WidgetTester t, String l) => t.widget<BrandButton>(find.widgetWithText(BrandButton, l));
  BrandButton go(WidgetTester t) => t.widget<BrandButton>(find.byKey(const ValueKey('people-go')));
  Future<void> tapText(WidgetTester t, String l) async { await t.ensureVisible(find.text(l)); await t.pumpAndSettle(); await t.tap(find.text(l)); await t.pumpAndSettle(); }

  testWidgets('people: the grid shows the shown people by photo count; taps mark, the button confirms the marked ones', (t) async {
    phoneView(t); final st = demo(Stage.faces); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.text('מי יהיה באלבום?'), findsOneWidget); expect(find.text('הזיהוי נעשה במכשיר בלבד'), findsOneWidget);
    final ps = st.people.shown(); expect([for (final p in ps) p.photos], [87, 54, 31, 12]);
    for (int i = 0; i < 4; i++) { expect(find.descendant(of: cell(i), matching: find.text('${ps[i].photos} תמונות')), findsOneWidget); }
    expect(cell(4), findsNothing);
    expect(t.getCenter(cell(0)).dx, greaterThan(t.getCenter(cell(1)).dx)); expect(t.getCenter(cell(1)).dx, greaterThan(t.getCenter(cell(2)).dx)); expect(t.getCenter(cell(3)).dy, greaterThan(t.getCenter(cell(0)).dy)); // RTL, 3 a row
    expect(go(t).onTap, isNull);
    await t.tap(cell(0)); await t.pump(); expect(go(t).label, 'המשך עם אדם אחד'); expect(go(t).onTap, isNotNull);
    await t.tap(cell(2)); await t.pump(); expect(go(t).label, 'המשך עם 2 אנשים');
    await t.tap(cell(0)); await t.pump(); expect(go(t).label, 'המשך עם אדם אחד'); await t.tap(cell(0)); await t.pump();
    await t.tap(find.text('המשך עם 2 אנשים')); await t.pumpAndSettle();
    expect(st.calls, contains('confirmPeople')); expect(st.people.chosenIds(), {ps[0].id, ps[2].id});
  });

  testWidgets('people: a selected face gets the sun ring and a check, and says so to the screen reader', (t) async {
    phoneView(t); final st = demo(Stage.faces); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    final h = t.ensureSemantics();
    expect(find.bySemanticsLabel('אדם, 87 תמונות'), findsOneWidget);
    await t.tap(cell(0)); await t.pump();
    expect(find.bySemanticsLabel('אדם, 87 תמונות, נבחר'), findsOneWidget);
    expect(t.widget<AnimatedScale>(find.byKey(const ValueKey('person-tick-0'))).scale, 1); expect(t.widget<AnimatedScale>(find.byKey(const ValueKey('person-tick-1'))).scale, 0);
    expect(((t.widget<AnimatedContainer>(find.byKey(const ValueKey('person-ring-0'))).decoration as BoxDecoration).border as Border).top.color, kSun);
    expect(t.getSize(cell(0)).height, greaterThanOrEqualTo(48)); expect(t.getSize(cell(0)).width, greaterThanOrEqualTo(48));
    h.dispose();
  });

  testWidgets('people: merge needs two marked people and asks first; cancel does nothing', (t) async {
    phoneView(t); final st = demo(Stage.faces); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(cell(0)); await t.pump(); expect(btn(t, 'איחוד').onTap, isNull); expect(btn(t, 'הסתרה').onTap, isNotNull);
    await t.tap(cell(1)); await t.pump(); expect(btn(t, 'איחוד').onTap, isNotNull);
    await tapText(t, 'איחוד'); expect(find.text('לאחד את 2 האנשים שסומנו לאדם אחד?'), findsOneWidget);
    await t.tap(find.text('ביטול')); await t.pumpAndSettle(); expect(find.text('לאחד את 2 האנשים שסומנו לאדם אחד?'), findsNothing); expect(st.calls, isNot(contains('mergePeople'))); expect(st.people.shown().length, 4);
    await tapText(t, 'איחוד'); await t.tap(find.text('אחדו')); await t.pumpAndSettle();
    expect(st.calls, contains('mergePeople')); expect(st.people.shown().length, 3); expect(st.people.shown().first.photos, 87);
    expect(go(t).label, 'המשך עם אדם אחד'); // the merged person stays marked, under its new id
  });

  testWidgets('people: hide, show hidden, select all, sensitivity', (t) async {
    phoneView(t); final st = demo(Stage.faces); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(btn(t, 'הסתרה').onTap, isNull); expect(t.widget<Pill>(find.widgetWithText(Pill, 'רגיל')).selected, isTrue); expect(find.text('רגישות'), findsOneWidget);
    await tapText(t, 'הציגו 1 מוסתרים'); expect(st.calls, contains('unhidePeople')); expect(st.people.shown().length, 5); expect(find.textContaining('מוסתרים'), findsNothing);
    await t.ensureVisible(cell(0)); await t.tap(cell(0)); await t.pump(); await tapText(t, 'הסתרה');
    expect(st.calls, contains('hidePeople')); expect(st.people.shown().length, 4); expect(st.people.shown().first.photos, 54); expect(find.text('הציגו 1 מוסתרים'), findsOneWidget); expect(go(t).onTap, isNull);
    await tapText(t, 'בחרו הכול'); expect(go(t).label, 'המשך עם 4 אנשים');
    await tapText(t, 'מאחד יותר'); expect(st.calls, contains('setSens')); expect(st.people.sens, 2); expect(t.widget<Pill>(find.widgetWithText(Pill, 'מאחד יותר')).selected, isTrue);
    expect(go(t).label, 'המשך עם 4 אנשים');
  });

  testWidgets('people: the marks follow the people when a regrouping changes their ids', (t) async {
    phoneView(t); final st = demo(Stage.faces); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(cell(0)); await t.tap(cell(1)); await t.pump();
    st.people.merge({st.people.shown()[2].id, st.people.shown()[3].id}); st.people.recluster(); st.notifyListeners(); await t.pumpAndSettle(); // new ids for everyone
    await tapText(t, 'המשך עם 2 אנשים');
    expect({for (final p in st.people.shown()) if (p.chosen) p.photos}, {87, 54});
  });

  testWidgets('people: while busy every action is off and the progress line shows', (t) async {
    phoneView(t); final st = demo(Stage.faces); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(cell(0)); await t.tap(cell(1)); await t.pump();
    st..busy = true..msg = 'מסדר מחדש את האנשים לפי הרגישות שנבחרה...'..notifyListeners(); await t.pumpAndSettle();
    expect(find.text(st.msg), findsOneWidget); expect(find.byKey(const ValueKey('people-busy')), findsOneWidget);
    expect(go(t).onTap, isNull); expect(btn(t, 'איחוד').onTap, isNull); expect(btn(t, 'הסתרה').onTap, isNull); expect(btn(t, 'בחרו הכול').onTap, isNull);
    await t.tap(cell(2), warnIfMissed: false); await t.pump();
    await t.ensureVisible(find.text('מאחד יותר')); await t.tap(find.text('מאחד יותר'), warnIfMissed: false); await t.pump();
    await t.ensureVisible(find.text('הציגו 1 מוסתרים')); await t.tap(find.text('הציגו 1 מוסתרים'), warnIfMissed: false); await t.pump();
    await t.tap(find.text('המשיכו בלי סינון'), warnIfMissed: false); await t.pump();
    expect(st.calls.where((c) => c != 'personCovers'), isEmpty);
    st..busy = false..msg = ''..notifyListeners(); await t.pumpAndSettle(); expect(go(t).label, 'המשך עם 2 אנשים'); expect(find.byKey(const ValueKey('people-busy')), findsNothing);
  });

  testWidgets('people: as a step of a scan, "continue without filter" turns the filter off and ranks; there is no back', (t) async {
    phoneView(t); final st = demo(Stage.faces); st.people.on = true; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.text('חזרה'), findsNothing);
    await tapText(t, 'המשיכו בלי סינון'); expect(st.calls, containsAllInOrder(['setUsePeople', 'rank'])); expect(st.usePeople, isFalse); expect(st.calls, isNot(contains('confirmPeople')));
  });

  testWidgets('people: opened from the results, back returns there unchanged', (t) async {
    phoneView(t); final st = demo(Stage.results); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(find.text('בחרו אנשים')); await t.pumpAndSettle(); expect(st.stage, Stage.faces);
    await t.tap(cell(0)); await t.pump();
    await t.tap(find.text('חזרה')); await t.pumpAndSettle();
    expect(st.stage, Stage.results); expect(st.results.keys, [2024, 2023]); expect(st.people.chosenIds(), isEmpty); expect(st.calls.where((c) => c != 'personCovers'), ['openPeople']);
  });

  testWidgets('people: opened from the years, "continue without filter" goes back with the filter off, nothing ranked', (t) async {
    phoneView(t); final st = demo(Stage.years); st.people..on = true..choose({st.people.shown().first.id}); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await tapText(t, 'החליפו'); expect(st.calls, contains('openPeople')); expect(st.stage, Stage.faces); expect(go(t).label, 'המשך עם אדם אחד'); // starts from the chosen set
    await tapText(t, 'המשיכו בלי סינון'); expect(st.calls, contains('setUsePeople')); expect(st.calls, isNot(contains('rank'))); expect(st.stage, Stage.years); expect(st.usePeople, isFalse);
  });

  testWidgets('years: the people toggle lines and the chosen people row', (t) async {
    phoneView(t); final st = demo(Stage.years); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.text('סינון לפי אנשים'), findsOneWidget);
    st.people.on = true; st.notifyListeners(); await t.pumpAndSettle(); expect(find.text('האנשים ייבחרו אחרי הסריקה'), findsOneWidget); expect(find.text('החליפו'), findsNothing);
    st.people.choose({for (final p in st.people.shown()) p.id}); st.notifyListeners(); await t.pumpAndSettle();
    expect(find.text('האנשים ייבחרו אחרי הסריקה'), findsNothing); expect(find.byKey(const ValueKey('people-row')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('people-row')), matching: find.byKey(const ValueKey('face-img'))), findsNWidgets(4));
    st.notifyListeners(); await t.pumpAndSettle(); expect(st.calls.where((c) => c == 'personCovers').length, 1); // loaded once, not on every rebuild
    await tapText(t, 'החליפו'); expect(st.calls, contains('openPeople'));
    st..stage = Stage.years..peopleReady = false..notifyListeners(); await t.pumpAndSettle();
    expect(find.text('זיהוי אנשים לא זמין במכשיר הזה'), findsOneWidget); expect(t.widget<Switch>(find.byType(Switch)).onChanged, isNull);
  });

  testWidgets('the people row shows up to five faces, then +N; a missing face is a neutral circle', (t) async {
    phoneView(t); final st = demo(Stage.results);
    final pp = st.people; for (int j = 0; j < 4; j++) { for (int k = 0; k < 3; k++) { pp.add('demo-extra-$k-$j', [FaceRec(b: [0.1, 0.1, 0.3, 0.3], e: quantize(Float32List(128)..[125 + k] = 1..[(k * 7 + j) % 125] = 0.05), q: 50)]); } }
    pp..recluster()..unhideAll(); pp..on = true..choose({for (final p in pp.shown()) p.id}); st.picksFiltered = true;
    final n = pp.chosenIds().length; expect(n, greaterThan(5));
    await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    final row = find.byKey(const ValueKey('people-row'));
    expect(find.descendant(of: row, matching: find.byKey(const ValueKey('face-img'))), findsNWidgets(5)); expect(find.descendant(of: row, matching: find.text('+${n - 5}')), findsOneWidget);
    expect(find.text('החליפו'), findsOneWidget); expect(find.text('בחרו אנשים'), findsNothing);
    final s2 = _NoCovers(); final d = demo(Stage.results); s2..stage = d.stage..token = d.token..yearCounts = d.yearCounts..all = d.all..faceStore = d.faceStore..peopleReady = true; s2.chosenYears.addAll(d.chosenYears); s2.results.addAll(d.results);
    s2.people..on = true..choose({s2.people.shown().first.id}); s2.picksFiltered = true;
    await t.pumpWidget(host(s2, reduce: true)); await t.pumpAndSettle(); expect(t.takeException(), isNull);
    expect(find.descendant(of: find.byKey(const ValueKey('people-row')), matching: find.byIcon(Icons.person_rounded)), findsOneWidget);
  });

  testWidgets('people screen: covers load in batches of at most 6, every face shows', (t) async {
    phoneView(t); final st = demo(Stage.faces), pp = st.people;
    for (int j = 0; j < 4; j++) { for (int k = 0; k < 4; k++) { pp.add('demo-extra-$k-$j', [FaceRec(b: [0.1, 0.1, 0.3, 0.3], e: quantize(Float32List(128)..[124 + k] = 1..[(k * 7 + j) % 124] = 0.05), q: 50)]); } }
    pp.recluster(); final n = pp.shown().length; expect(n, greaterThan(6));
    await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(st.coverBatches.every((b) => b <= 6), isTrue); expect(st.coverBatches.fold<int>(0, (a, b) => a + b), n); expect(st.coverBatches.length, greaterThan(1));
    expect(find.descendant(of: find.byKey(const ValueKey('person-0')), matching: find.byKey(const ValueKey('face-img'))), findsOneWidget);
    await t.scrollUntilVisible(find.byKey(ValueKey('person-${n - 1}')), 120, scrollable: find.descendant(of: find.byKey(const ValueKey('people-list')), matching: find.byType(Scrollable)).first); await t.pumpAndSettle();
    expect(find.descendant(of: find.byKey(ValueKey('person-${n - 1}')), matching: find.byKey(const ValueKey('face-img'))), findsOneWidget);
  });

  testWidgets('personCovers: two persons with the same id and different covers get their own crops', (t) async {
    final st = _Crops(); final d = demo(Stage.faces); st..all = [demoShot(100, 2024), demoShot(101, 2024)]..faceStore = d.faceStore..peopleReady = true;
    const a = Person(id: 7, faces: 3, photos: 3, cover: 'demo-100#0', chosen: false, hidden: false), b = Person(id: 7, faces: 3, photos: 3, cover: 'demo-101#0', chosen: false, hidden: false);
    final m = await st.personCovers([a, b]);
    expect(m.keys.toSet(), {'demo-100#0', 'demo-101#0'}); expect(m['demo-100#0'], [100]); expect(m['demo-101#0'], [101]);
    expect(await st.personCovers([b]), {'demo-101#0': [101]}); expect(st.crops, 2, reason: 'kept for the session by face key');
  });

  testWidgets('results: the people row claims a filter only when the picks were ranked from the chosen people', (t) async {
    phoneView(t); final st = demo(Stage.results); st.people..on = true..choose({st.people.shown().first.id}); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.text('ללא סינון לפי אנשים'), findsOneWidget); expect(find.text('מסוננות לפי'), findsNothing); expect(find.text('בחרו אנשים'), findsOneWidget);
    st..picksFiltered = true..notifyListeners(); await t.pumpAndSettle();
    expect(find.text('מסוננות לפי'), findsOneWidget); expect(find.byKey(const ValueKey('people-row')), findsOneWidget); expect(find.text('החליפו'), findsOneWidget);
  });

  testWidgets('years: with the filter on and nobody chosen, "בחרו אנשים" opens the people screen once people were found', (t) async {
    phoneView(t); final st = demo(Stage.years); st.people.on = true; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.text('האנשים ייבחרו אחרי הסריקה'), findsOneWidget);
    await tapText(t, 'בחרו אנשים'); expect(st.calls, contains('openPeople')); expect(st.stage, Stage.faces); expect(st.peopleFrom, Stage.years);
    final e = demo(Stage.years)..faceStore = FaceStore(''); e.people.on = true; await t.pumpWidget(host(e, reduce: true)); await t.pumpAndSettle();
    expect(find.text('האנשים ייבחרו אחרי הסריקה'), findsOneWidget); expect(find.text('בחרו אנשים'), findsNothing);
  });

  testWidgets('years: while the people model loads the toggle is off and disabled, and "unavailable" shows only once the load ended', (t) async {
    phoneView(t); final st = demo(Stage.years)..peopleReady = false..demoLoading = true; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.ensureVisible(find.text('סינון לפי אנשים')); await t.pumpAndSettle();
    expect(find.text('זיהוי אנשים לא זמין במכשיר הזה'), findsNothing); expect(t.widget<Switch>(find.byType(Switch)).onChanged, isNull); expect(t.widget<Switch>(find.byType(Switch)).value, isFalse);
    st..demoLoading = false..notifyListeners(); await t.pumpAndSettle(); expect(find.text('זיהוי אנשים לא זמין במכשיר הזה'), findsOneWidget);
  });

  // Real AppState run logic (no plugins are reached unless noted): the run guard, ranking outcomes, the automatic run and "continue without filter".
  testWidgets('resetCache runs under the run guard: a scan asked for meanwhile is refused', (t) async {
    final st = AppState()..stage = Stage.results; final f = st.resetCache();
    expect(await st.scanAll(), isFalse); await f;
    expect(st.stage, Stage.years); expect(await st.scanAll().timeout(const Duration(seconds: 5)), isTrue, reason: 'the guard is free again');
  });

  // The gallery plugin answers every call with an error (demo), as a failing plugin would.
  void failingGallery() { final mm = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger, ch = const MethodChannel('com.fluttercandies/photo_manager'); mm.setMockMethodCallHandler(ch, (c) async => throw PlatformException(code: 'demo')); addTearDown(() => mm.setMockMethodCallHandler(ch, null)); }

  testWidgets('ranking that throws (the gallery plugin fails) ends on the results with an error line, and the guard is free', (t) async {
    failingGallery(); final st = AppState(); final d = demo(Stage.results); st..all = d.all..analyzed = d.analyzed; st.chosenYears.addAll(d.chosenYears);
    await st.rank();
    expect(st.stage, Stage.results); expect(st.msg, 'הבחירה נכשלה, נסו שוב'); expect(st.prog, 1);
    st.msg = ''; await st.rank(); expect(st.msg, 'הבחירה נכשלה, נסו שוב', reason: 'a second ranking was not refused');
  });

  testWidgets('ranking from chosen people with no photo of them: empty results explain why; an unfiltered run says nothing', (t) async {
    final st = AppState(); final d = demo(Stage.years); st..all = d.all..faceStore = d.faceStore..peopleReady = true..stage = Stage.faces; st.chosenYears.addAll(d.chosenYears);
    st.analyzed = st.all.where((s) => st.chosenYears.contains(s.year)).toList();
    st.people..on = true..choose({st.people.shown().first.id}); // demo people are in demo-100.., the analysed photos are demo-0..: none of them has a chosen face
    await st.rank();
    expect(st.stage, Stage.results); expect(st.results.values.expand((l) => l), isEmpty); expect(st.picksFiltered, isTrue); expect(st.msg, 'לא נמצאו תמונות של האנשים שנבחרו בשנים האלה');
    st..autoMode = true..analyzed = []; await st.rank(); st.autoMode = false; // unfiltered, nothing analysed: no agent call either
    expect(st.picksFiltered, isFalse); expect(st.msg, '');
  });

  testWidgets('the automatic run stops when its scan is refused: nothing is uploaded and its settings are reset', (t) async {
    SharedPreferences.setMockInitialValues({}); failingGallery(); // the re-list before the run finds nothing new
    final st = _AutoRefused(); final d = demo(Stage.results); st..all = d.all..yearCounts = d.yearCounts..token = 'demo-token'..stage = Stage.results; st.results.addAll(d.results);
    await st.autoRun();
    expect(st.calls, ['scanAll']); expect(st.autoMode, isFalse); expect(st.perYear, 120);
  });

  testWidgets('an automatic run whose scan fails uploads nothing and leaves the book and tab alone', (t) async {
    SharedPreferences.setMockInitialValues({}); failingGallery(); // the re-list finds nothing; every analysis fails
    final st = _AutoUpload()..cache = _BadSave(); final d = demo(Stage.results); st..all = d.all..yearCounts = d.yearCounts..token = 'demo-token'..stage = Stage.years..tab = 0; st.results.addAll(d.results); st.book.pageLayouts = ['demo-layout'];
    await st.autoRun();
    expect(st.calls, isEmpty, reason: 'no upload of the old picks'); expect(st.book.pageLayouts, ['demo-layout']); expect(st.tab, 0); expect(st.msg, 'הסריקה נכשלה, נסו שוב'); expect(st.autoMode, isFalse); expect(st.perYear, 120);
  });

  testWidgets('continue without filter decides first: back leaves the people screen before the save; ranking holds busy until it starts', (t) async {
    final a = _SlowToggle(); a..faceStore = demoPeople()..peopleReady = true..stage = Stage.faces..peopleFrom = Stage.years; a.people.on = true;
    final fa = a.skipPeople();
    expect(a.stage, Stage.years); expect(a.busy, isTrue); await a.confirmPeople({a.people.shown().first.id}); expect(a.people.chosenIds(), isEmpty, reason: 'nothing else starts meanwhile');
    a.gate.complete(); await fa; expect(a.busy, isFalse); expect(a.usePeople, isFalse); expect(a.calls, ['setUsePeople']);
    final b = _SlowToggle(); b..faceStore = demoPeople()..peopleReady = true..stage = Stage.faces; b.people.on = true;
    final fb = b.skipPeople();
    expect(b.stage, Stage.faces); expect(b.busy, isTrue); await b.skipPeople(); await b.scan(); expect(b.calls, ['setUsePeople']); expect(b.stage, Stage.faces, reason: 'the scan was refused');
    b.gate.complete(); await fb; expect(b.busy, isFalse); expect(b.calls, ['setUsePeople', 'rank']);
  });

  testWidgets('people: system back goes where "חזרה" goes (results, years), returns to the picks or the years as a step of a scan, does nothing while busy, never closes the app', (t) async {
    final pops = <String>[], mm = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    mm.setMockMethodCallHandler(SystemChannels.platform, (c) async { if (c.method == 'SystemNavigator.pop') pops.add(c.method); return null; }); addTearDown(() => mm.setMockMethodCallHandler(SystemChannels.platform, null));
    phoneView(t); final st = demo(Stage.faces); st.people..on = true..choose({st.people.shown().first.id}); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(cell(1)); await t.pump(); // a mark on screen only
    st..busy = true..notifyListeners(); await t.pump(); await t.binding.handlePopRoute(); await t.pumpAndSettle(); expect(st.stage, Stage.faces, reason: 'busy: nothing');
    st..busy = false..notifyListeners(); await t.pump(); await t.binding.handlePopRoute(); await t.pumpAndSettle();
    expect(st.stage, Stage.years); expect(st.calls.where((c) => c != 'personCovers'), isEmpty, reason: 'no ranking, no confirm'); expect(st.people.chosenIds().length, 1); expect(st.usePeople, isTrue);
    final r = demo(Stage.results); await t.pumpWidget(host(r, reduce: true)); await t.pumpAndSettle();
    await t.tap(find.text('בחרו אנשים')); await t.pumpAndSettle(); expect(r.stage, Stage.faces);
    await t.binding.handlePopRoute(); await t.pumpAndSettle(); expect(r.stage, Stage.results); expect(r.results.keys, [2024, 2023]); expect(r.peopleFrom, isNull);
    final y = demo(Stage.years); y.people.on = true; await t.pumpWidget(host(y, reduce: true)); await t.pumpAndSettle();
    await tapText(t, 'בחרו אנשים'); expect(y.stage, Stage.faces); await t.binding.handlePopRoute(); await t.pumpAndSettle(); expect(y.stage, Stage.years);
    final m = demo(Stage.results); m.stage = Stage.faces; await t.pumpWidget(host(m, reduce: true)); await t.pumpAndSettle(); // a scan step started from the picks ("סרקו עוד"): the picks are still there
    await t.binding.handlePopRoute(); await t.pumpAndSettle(); expect(m.stage, Stage.results); expect(m.results.keys, [2024, 2023]); expect(m.calls.where((c) => c != 'personCovers'), isEmpty);
    expect(pops, isEmpty, reason: 'the app was never closed from the people screen');
  });

  testWidgets('restore: the people row follows the run that made the picks, not the filter as it is now', (t) async {
    final mm = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger, ch = const MethodChannel('com.fluttercandies/photo_manager');
    mm.setMockMethodCallHandler(ch, (c) async => c.method == 'getThumb' ? demoPng(1) : null); addTearDown(() => mm.setMockMethodCallHandler(ch, null)); // demo thumbnails
    final dir = Directory.systemTemp.createTempSync(); addTearDown(() => dir.deleteSync(recursive: true));
    for (final f in [false, true]) {
      final st = AppState(), d = demo(Stage.years), c = ScanCache('${dir.path}/c.json'), s = d.all.first;
      c.putShot(s.a.id, s.toRec()); c.putRank(s.a.id, RankRec(p: shortKey(kPromptHe), score: 90, faces: 1, caption: 'כיתוב הדגמה')); c.last = LastRun([s.year], {s.year: [LastPick(s.a.id)]}, filtered: f);
      st..all = d.all..yearCounts = d.yearCounts..faceStore = d.faceStore..peopleReady = true..cache = c; st.people..on = true..choose({st.people.shown().first.id});
      expect(await st.restore(), isTrue); expect(st.stage, Stage.results); expect(st.picksFiltered, f, reason: 'run filtered: $f');
    }
  });

  testWidgets('restore before the people load: a filtered run gets its chosen-face scores once the people are ready, with nothing ranked', (t) async {
    final mm = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger, ch = const MethodChannel('com.fluttercandies/photo_manager');
    mm.setMockMethodCallHandler(ch, (c) async => c.method == 'getThumb' ? demoPng(1) : null); addTearDown(() => mm.setMockMethodCallHandler(ch, null)); // demo thumbnails
    final st = AppState(), c = ScanCache(''), s = demoShot(100, 2024), pk = shortKey(kPromptHe); // demo-100 has faces of the demo people (smile 0.8, eyes 0.9); the shot's own values are 0.6 and 0.8
    c.putShot(s.a.id, s.toRec()); c.putRank(s.a.id, RankRec(p: pk, score: 90, faces: 0)); c.last = LastRun([2024], {2024: [LastPick(s.a.id, 'u/demo/1.jpg', nowSec())]}, filtered: true);
    st..all = [s]..yearCounts = {2024: 1}..faceStore = demoPeople()..cache = c; st.people..on = true..choose({st.people.shown().first.id}); // the store is there, the load has not ended: peopleReady false
    expect(await st.restore(), isTrue); final p = st.results[2024]!.single, s0 = p.score;
    expect(s0, finalScore(agentScore: 90, agentSmile: null, agentEyes: null, devSmile: s.smile, devEyes: s.eyes, hasFaces: true));
    st..peopleReady = true..busy = true; st.rescorePicks(); expect(p.score, s0, reason: 'held back while busy (an upload may hold these picks)');
    st.busy = false; st.rescorePicks(); expect(st.results[2024]!.single, same(p), reason: 'the same Pick object, updated in place');
    final s1 = finalScore(agentScore: 90, agentSmile: null, agentEyes: null, devSmile: 0.8, devEyes: 0.9, hasFaces: true); expect(p.score, s1); expect(s1, isNot(s0));
    expect(p.obj, 'u/demo/1.jpg'); expect(st.stage, Stage.results);
    p.score = 1; st.rescorePicks(); expect(p.score, 1, reason: 'once only');
    // the people load ends while restore awaits its thumbnails: restore itself rescores at its end
    final st2 = AppState(), c2 = ScanCache(''); c2.putShot(s.a.id, s.toRec()); c2.putRank(s.a.id, RankRec(p: pk, score: 90, faces: 0)); c2.last = LastRun([2024], {2024: [LastPick(s.a.id)]}, filtered: true);
    st2..all = [s]..yearCounts = {2024: 1}..faceStore = demoPeople()..cache = c2; st2.people..on = true..choose({st2.people.shown().first.id});
    final f = st2.restore(); st2.peopleReady = true; expect(await f, isTrue); expect(st2.results[2024]!.single.score, s1);
  });

  testWidgets('photos whose analysis fails count as scanned for the session, are retried on two later scans, then given up until they change; a scan where everything failed does not count', (t) async {
    // demo gallery: photos "demo-ok-*" give a small painted JPEG, every other photo fails (the plugin throws)
    final ok = Uint8List.fromList(img.encodeJpg(img.fill(img.Image(width: 64, height: 64), color: img.ColorRgb8(200, 120, 60))));
    final mm = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger, ch = const MethodChannel('com.fluttercandies/photo_manager');
    mm.setMockMethodCallHandler(ch, (c) async { if (c.method == 'getThumb' && ((c.arguments as Map)['id'] as String).startsWith('demo-ok')) return ok; throw PlatformException(code: 'demo'); }); addTearDown(() => mm.setMockMethodCallHandler(ch, null));
    final dir = Directory.systemTemp.createTempSync(); addTearDown(() => dir.deleteSync(recursive: true)); final path = '${dir.path}/c.json';
    // one AppState per app session, reading what the last one saved; [healthy]: one more photo that analyses (its agent row is cached, so ranking makes no call)
    Future<AppState> session({String? healthy}) async {
      final c = ScanCache(path); await c.load(); final st = AppState()..all = [for (int i = 0; i < 4; i++) demoShot(i, 2024)]..cache = c; st.chosenYears.add(2024);
      if (healthy != null) { st.all.add(Shot(AssetEntity(id: healthy, typeInt: 1, width: 4000, height: 3000), DateTime(2024, 6, 6))); c.putRank(healthy, RankRec(p: shortKey(kPromptHe), score: 80, faces: 0)); }
      return st;
    }
    await t.runAsync(() async { // real file I/O and Isolate.run
      final z = await session(); expect(await z.scanAll(), isTrue); expect(z.scannedCount, z.scanTotal, reason: 'tried this session'); expect(z.cache!.fails('demo-0', 0), 0, reason: 'nothing analysed in that scan: not counted');
      for (int n = 1; n <= kFailTries; n++) {
        final st = await session(healthy: 'demo-ok-$n'); expect(st.scannedCount, 0, reason: 'scan $n: tried again');
        expect(await st.scanAll(), isTrue); expect(st.scannedCount, st.scanTotal, reason: 'the coverage row goes away'); expect(st.cache!.fails('demo-0', 0), n); expect(st.cache!.shot('demo-ok-$n', 0), isNotNull);
        await st.scanAll(); expect(st.cache!.fails('demo-0', 0), n, reason: 'not planned again in the same session');
        if (n == 1) { // a later scan of the same session that only meets a failing photo still records it: this session analysed something
          st.all.add(demoShot(9, 2024)); await st.scanAll(); expect(st.cache!.fails('demo-9', 0), 1);
        }
      }
      final st = await session(); expect(st.scannedCount, st.scanTotal, reason: 'given up after $kFailTries failed scans');
      st.all = [Shot(AssetEntity(id: 'demo-0', typeInt: 1, width: 4000, height: 3000, modifiedDateSecond: 99), DateTime(2024, 3, 3)), ...st.all.skip(1)];
      expect(st.scannedCount, st.scanTotal - 1, reason: 'a changed photo is tried again');
    });
  });

  testWidgets('a scan whose tail throws (a cache save fails) ends on a usable stage with an error line, and the guard is free', (t) async {
    final st = AppState()..cache = _BadSave();
    expect(await st.scanAll(), isFalse, reason: 'the failure is reported'); expect(st.stage, Stage.years); expect(st.msg, 'הסריקה נכשלה, נסו שוב');
    st..cache = null..msg = ''; expect(await st.scanAll(), isTrue); expect(st.stage, Stage.results, reason: 'the guard is free again');
    final r = AppState()..cache = _BadSave(); r.results.addAll(demo(Stage.results).results); await r.scanAll();
    expect(r.stage, Stage.results, reason: 'picks on screen: back on them'); expect(r.msg, 'הסריקה נכשלה, נסו שוב');
  });

  testWidgets('resetCache holds busy with a line while it runs and releases both, also when it throws', (t) async {
    final st = AppState()..stage = Stage.years; final f = st.resetCache();
    expect(st.busy, isTrue); expect(st.msg, 'מאפס את הסריקה...'); await st.scan(); expect(st.stage, Stage.years, reason: 'a scan is refused meanwhile');
    await f; expect(st.busy, isFalse); expect(st.msg, ''); expect(st.stage, Stage.years);
    final b = AppState()..stage = Stage.years..cache = _BadClear();
    await expectLater(b.resetCache(), throwsA(isA<FileSystemException>())); expect(b.busy, isFalse); expect(b.msg, ''); b.cache = null; expect(await b.scanAll(), isTrue, reason: 'the guard is free');
  });

  testWidgets('results: the scan coverage row shows with the filter on, scans more, and hides while busy or with the filter off', (t) async {
    phoneView(t); final st = demo(Stage.results)..demoScanned = 240..demoTotal = 1459; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.textContaining('נסרקו'), findsNothing); expect(find.text('סרקו עוד'), findsNothing);
    st.people.on = true; st.notifyListeners(); await t.pumpAndSettle();
    expect(find.text('נסרקו 240 מתוך 1459 תמונות'), findsOneWidget); await t.tap(find.text('סרקו עוד')); expect(st.calls, contains('scanMore'));
    st..busy = true..notifyListeners(); await t.pumpAndSettle(); expect(find.text('סרקו עוד'), findsNothing);
    st..busy = false..demoScanned = 1459..notifyListeners(); await t.pumpAndSettle(); expect(find.textContaining('נסרקו'), findsNothing);
  });

  testWidgets('a very long msg stays on one or two lines without overflow', (t) async {
    const sz = Size(320, 568); phoneView(t, size: sz); final st = demo(Stage.scanning)..msg = 'א' * 200;
    await t.pumpWidget(host(st, size: sz, reduce: true)); await t.pumpAndSettle(); expect(t.takeException(), isNull);
    final m = t.widget<Text>(find.text('א' * 200)); expect(m.maxLines, 2);
  });

  testWidgets('results: year hero, moments line, rail and actions', (t) async {
    phoneView(t); final st = demo(Stage.results); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.text('2024'), findsWidgets); expect(find.text('3 רגעים'), findsWidgets); expect(find.byType(KenBurns), findsWidgets); expect(find.byType(Scrim), findsWidgets);
    expect(t.widget<Pill>(find.widgetWithText(Pill, '2023')).glass, isTrue);
    await t.tap(find.widgetWithText(Pill, '2023')); await t.pumpAndSettle(); expect(st.fYear, 2023);
    await t.tap(find.text('העלו את הנבחרות')); expect(st.calls, contains('uploadPicks'));
    await t.tap(find.text('מחדש')); await t.pumpAndSettle(); expect(st.stage, Stage.years);
  });

  testWidgets('results run edge to edge; the action buttons sit above the nav', (t) async {
    phoneView(t); await t.pumpWidget(host(demo(Stage.results), reduce: true)); await t.pumpAndSettle();
    expect(t.getTopLeft(find.byKey(const ValueKey('hero-2024'))), Offset.zero);
    expect(t.getBottomLeft(find.text('העלו את הנבחרות')).dy, lessThan(t.getTopLeft(find.byType(GlassNav)).dy));
  });

  testWidgets('results: the person row, upload card and messages keep their conditions', (t) async {
    phoneView(t); final st = demo(Stage.results)..msg = 'מגבלת הסוכן הושגה, נסו שוב בעוד דקה או מחר'; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.text('ללא סינון לפי אנשים'), findsOneWidget); expect(find.text(st.msg), findsOneWidget);
    await t.tap(find.text('בחרו אנשים')); await t.pumpAndSettle(); expect(st.calls, contains('openPeople')); expect(st.stage, Stage.faces);
    final s2 = demo(Stage.results)..upOk = 6..upMsg = 'הועלו 6 תמונות. הן ממתינות בענן הפרטי שלכם.'; await t.pumpWidget(host(s2, reduce: true)); await t.pumpAndSettle();
    expect(find.text('העלו שוב'), findsOneWidget); await t.drag(find.byKey(const ValueKey('hero-2024')), const Offset(0, -3000)); await t.pumpAndSettle();
    await t.tap(find.text('צפו באלבום באפליקציה')); await t.pumpAndSettle(); expect(s2.tab, 1);
  });

  testWidgets('tapping a pick opens the reason route with a Hero and closes on back', (t) async {
    phoneView(t); await t.pumpWidget(host(demo(Stage.results), reduce: true)); await t.pumpAndSettle();
    await t.tap(badge()); await t.pumpAndSettle();
    expect(find.text('למה נבחרה?'), findsOneWidget); expect(find.text('פירוט הציון'), findsOneWidget); expect(find.byType(Hero), findsWidgets);
    await t.binding.handlePopRoute(); await t.pumpAndSettle(); expect(find.text('למה נבחרה?'), findsNothing);
  });

  testWidgets('the reason screen closes on the close button and on the dimmed barrier', (t) async {
    phoneView(t); await t.pumpWidget(host(demo(Stage.results), reduce: true)); await t.pumpAndSettle();
    await t.tap(badge()); await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('why-close'))); await t.pumpAndSettle(); expect(find.text('למה נבחרה?'), findsNothing);
    await t.tap(badge()); await t.pumpAndSettle(); expect(find.text('למה נבחרה?'), findsOneWidget);
    await t.tapAt(const Offset(195, 30)); await t.pumpAndSettle(); expect(find.text('למה נבחרה?'), findsNothing);
  });

  testWidgets('the reason screen keeps every number and text', (t) async {
    phoneView(t); final st = demo(Stage.results); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(badge()); await t.pumpAndSettle();
    final p = st.results[2024]!.first;
    expect(find.text('96'), findsWidgets); expect(find.text(p.r.reason), findsOneWidget);
    for (final l in ['ציון הסוכן (Gemini)', 'חדות (מכשיר)', 'חשיפה (מכשיר)', 'חיוך (מכשיר)', 'עיניים פקוחות (מכשיר)', 'ייחודיות (מכשיר)', 'ציון סופי']) { expect(find.text(l), findsOneWidget); }
    expect(find.text('התאמה לאדם'), findsNothing); expect(find.text('${p.s.sharp}'), findsWidgets); expect(find.text('${(p.s.smile! * 100).round()}'), findsWidgets);
    expect(find.textContaining('הציון הסופי = ציון הסוכן'), findsOneWidget);
    final fills = t.widgetList<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).toList(); expect(fills.length, 7); expect(fills.first.value, closeTo(0.96, 1e-9)); expect(fills.first.color, scoreColor(96));
  });

  testWidgets('the reason screen shows who is in the photo, and no person-match bar', (t) async {
    phoneView(t); final st = demo(Stage.results); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    final p = st.results[2024]!.first; expect(st.people.peopleIn(p.s.a.id), isNotEmpty);
    await t.tap(badge()); await t.pumpAndSettle();
    expect(find.text('מי בתמונה'), findsOneWidget); expect(find.text('התאמה לאדם'), findsNothing);
    final shown = {for (final x in st.people.shown()) x.id}.intersection(st.people.peopleIn(p.s.a.id)).length;
    expect(find.descendant(of: find.byKey(const ValueKey('why-people')), matching: find.byKey(const ValueKey('face-img'))), findsNWidgets(shown));
    await t.tap(find.byKey(const ValueKey('why-close'))); await t.pumpAndSettle();
    st.results[2024]![0] = Pick(demoShot(500, 2024), p.r, p.thumb, p.score); st.notifyListeners(); await t.pumpAndSettle();
    await t.tap(badge()); await t.pumpAndSettle(); expect(find.text('למה נבחרה?'), findsOneWidget); expect(find.text('מי בתמונה'), findsNothing);
  });

  testWidgets('the reason screen shows an unmeasured smile as not measured, and the final score', (t) async {
    phoneView(t); final st = demo(Stage.results); st.results[2024]!.first.s.smile = null; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(badge()); await t.pumpAndSettle();
    expect(find.text('לא נמדד'), findsWidgets); expect(find.text('ציון סופי'), findsOneWidget); expect(t.takeException(), isNull);
  });

  testWidgets('a year with zero picks shows the existing empty text', (t) async {
    phoneView(t); final st = demo(Stage.results); st.results[2022] = []; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(find.widgetWithText(Pill, '2022')); await t.pumpAndSettle();
    expect(find.text('לא נמצאו התאמות בשנה הזו'), findsOneWidget); expect(t.takeException(), isNull);
  });

  testWidgets('a 120-character caption is ellipsised on the rail', (t) async {
    const sz = Size(320, 568); phoneView(t, size: sz); final st = demo(Stage.results); final p = st.results[2024]!.first; final c = 'ב' * 120;
    st.results[2024]![0] = Pick(p.s, RankRow(0, 96, 0, 2, 80, 90, 'חוץ', c, p.r.reason), p.thumb, 96);
    await t.pumpWidget(host(st, size: sz, reduce: true)); await t.pumpAndSettle(); expect(t.takeException(), isNull);
    final w = t.widget<Text>(find.text(c)); expect(w.maxLines, 1); expect(w.overflow, TextOverflow.ellipsis);
  });

  testWidgets('Ken Burns runs only in the section on screen', (t) async {
    phoneView(t); await t.pumpWidget(host(demo(Stage.results))); await t.pump(const Duration(seconds: 1));
    bool on(int y) => t.widget<KenBurns>(find.byKey(ValueKey('kb-$y'))).active;
    expect(on(2024), isTrue); expect(t.hasRunningAnimations, isTrue);
    await t.drag(find.byKey(const ValueKey('hero-2024')), const Offset(0, -700)); await t.pump(const Duration(seconds: 1));
    expect(on(2023), isTrue); expect(find.byKey(const ValueKey('kb-2024')).evaluate().isEmpty || !on(2024), isTrue);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('heroes load a larger thumbnail on results only and fall back to the pick thumb', (t) async {
    phoneView(t); const ch = MethodChannel('com.fluttercandies/photo_manager'); final mm = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger; final sizes = <Object?>[];
    mm.setMockMethodCallHandler(ch, (c) async { if (c.method != 'getThumb') return null; sizes.add(((c.arguments as Map)['option'] as Map)['width']); return demoPng(9, w: 200, h: 150); }); addTearDown(() => mm.setMockMethodCallHandler(ch, null));
    final st = demo(Stage.results); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(sizes, isNotEmpty); expect(sizes.every((w) => w == 1080), isTrue);
    final img = t.widget<Image>(find.descendant(of: find.byKey(const ValueKey('kb-2024')), matching: find.byType(Image)));
    expect((img.image as MemoryImage).bytes, isNot(same(st.results[2024]!.first.thumb)));
    mm.setMockMethodCallHandler(ch, (c) async => throw PlatformException(code: 'x'));
    final s2 = demo(Stage.results); await t.pumpWidget(host(s2, reduce: true)); await t.pumpAndSettle(); expect(t.takeException(), isNull);
    final i2 = t.widget<Image>(find.descendant(of: find.byKey(const ValueKey('kb-2024')), matching: find.byType(Image)));
    expect((i2.image as MemoryImage).bytes, same(s2.results[2024]!.first.thumb));
  });

  test('cover default is sun yellow, saved index still wins', () async {
    expect(BookCfg().cc.bg, const Color(0xFFFFD21F)); expect(BookCfg().cc.fg, const Color(0xFF1B1915)); expect(kCoverColors.length, 8); expect(kCoverColors[0].name, 'ורוד'); expect(kCoverColors[5].name, 'צהוב');
    SharedPreferences.setMockInitialValues({'b_color': 0}); final b = BookCfg(); await b.load(); expect(b.color, 0);
  });

  test('cover painters draw no emoji and the cover text is Fredoka', () {
    final b = BookCfg()..subtitle = 'דמו'; final r = ui.PictureRecorder(); final c = Canvas(r);
    FrontPainter(b).paint(c, const Size(210, 297)); SpreadPainter(b, 210, 6).paint(c, const Size(426, 297)); r.endRecording().dispose();
    final src = File('lib/book.dart').readAsStringSync();
    expect(RegExp(r'[\u{1F300}-\u{1FAFF}]', unicode: true).hasMatch(src), isFalse); expect(src, contains("'SmileyON'"));
    expect(RegExp("fontFamily: (fredoka \\? )?'Fredoka'").allMatches(src).length, 2); expect(RegExp(r'fredoka: true').allMatches(src).length, 2);
  });

  testWidgets('album: tap toggles cart; a missing image shows a placeholder', (t) async {
    phoneView(t); final st = demo(Stage.results, tab: 1); final n = st.cart.length; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(find.byType(Image).last); await t.pump(); expect(st.cart.length, isNot(n)); expect(t.takeException(), isNull);
    expect(find.byKey(const ValueKey('missing-demo/photo_4.jpg')), findsOneWidget);
    await t.tap(find.text('רענון')); expect(st.calls, contains('loadAlbum'));
  });

  testWidgets('album: grid gaps 3, the grid scrolls under the nav, refresh sits above it', (t) async {
    phoneView(t); await t.pumpWidget(host(demo(Stage.results, tab: 1), reduce: true)); await t.pumpAndSettle();
    final g = t.widget<GridView>(find.byType(GridView)); final d = g.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount; expect([d.mainAxisSpacing, d.crossAxisSpacing], [3, 3]);
    expect(t.getBottomLeft(find.byType(GridView)).dy, 844); expect((g.padding as EdgeInsets).bottom, greaterThan(60));
    expect(t.getBottomLeft(find.text('רענון')).dy, lessThan(t.getTopLeft(find.byType(GlassNav)).dy));
    final sel = t.widget<AnimatedScale>(find.byKey(const ValueKey('tick-demo/photo_0.jpg'))); expect(sel.scale, 1); expect(sel.curve, kSpring);
  });

  testWidgets('cart: tap removes, checkout stays disabled', (t) async {
    phoneView(t); final st = demo(Stage.results, tab: 3); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.byType(CountUp), findsOneWidget);
    await t.tap(find.byType(Image).first); await t.pump(); expect(st.cart.length, 1);
    expect(t.widget<BrandButton>(find.widgetWithText(BrandButton, 'המשך להזמנה (בקרוב)')).onTap, isNull);
    expect(t.getBottomLeft(find.text('המשך להזמנה (בקרוב)')).dy, lessThan(t.getTopLeft(find.byType(GlassNav)).dy));
  });

  testWidgets('book: cover editor and layout picker open, export is wired', (t) async {
    phoneView(t); final st = demo(Stage.results, tab: 2); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(find.text('ייצוא PDF')); expect(st.calls, contains('exportPdf'));
    await t.tap(find.text('עיצוב כריכה')); await t.pumpAndSettle(); expect(find.text('כותרת משנה'), findsOneWidget); expect(find.text('סיום'), findsOneWidget);
    BoxBorder? ring(int i) => (t.widget<AnimatedContainer>(find.byKey(ValueKey('swatch-$i'))).decoration as BoxDecoration).border;
    expect((ring(5) as Border).top.color, kInk); expect((ring(0) as Border).top.color, isNot(kInk));
    await t.tap(find.byKey(const ValueKey('swatch-0'))); await t.pumpAndSettle(); expect(st.book.color, 0); expect((ring(0) as Border).top.color, kInk);
    await t.ensureVisible(find.text('סיום')); await t.tap(find.text('סיום')); await t.pumpAndSettle(); expect(find.text('כותרת משנה'), findsNothing);
    await t.drag(find.byType(PageView), const Offset(320, 0)); await t.pumpAndSettle();
    await t.tap(find.text('סידור עמוד').first); await t.pumpAndSettle(); expect(find.text('סידור עמוד 1'), findsOneWidget);
    final sel = t.widgetList<LayoutThumb>(find.byType(LayoutThumb)).where((l) => l.selected).toList(); expect(sel.length, 1);
    final box = t.widget<Container>(find.descendant(of: find.byWidget(sel.first), matching: find.byType(Container)).first); expect(((box.decoration as BoxDecoration).border as Border).top.color, kInk);
  });

  testWidgets('empty album and empty cart show EmptyArt and the existing texts', (t) async {
    phoneView(t); final a = demo(Stage.results, tab: 1)..album = []..cart.clear(); await t.pumpWidget(host(a, reduce: true)); await t.pumpAndSettle();
    expect(find.byType(EmptyArt), findsOneWidget); expect(find.text('עוד אין תמונות'), findsOneWidget); expect(find.text('רענון'), findsOneWidget);
    final c = demo(Stage.results, tab: 3)..cart.clear(); await t.pumpWidget(host(c, reduce: true)); await t.pumpAndSettle();
    expect(find.byType(EmptyArt), findsOneWidget); expect(find.text('העגלה ריקה'), findsOneWidget); expect(t.takeException(), isNull);
  });

  testWidgets('loops stop under reduced motion', (t) async {
    await t.pumpWidget(MediaQuery(data: const MediaQueryData(disableAnimations: true), child: const Directionality(textDirection: TextDirection.rtl, child: KenBurns(child: SizedBox()))));
    await t.pumpAndSettle(); expect(t.hasRunningAnimations, isFalse);
  });

  // ---- Reopen on the last picks, new-photos row, full rescan.
  // The years list is lazy: scroll it until the full-rescan action is built and on screen.
  Future<void> toReset(WidgetTester t) async { await t.scrollUntilVisible(find.text('סריקה מלאה מחדש'), 200, scrollable: find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)).first); await t.pumpAndSettle(); }
  testWidgets('results: the new-photos row shows the count and its update button scans', (t) async {
    phoneView(t); final st = demo(Stage.results)..newCount = 7; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.text('נוספו 7 תמונות חדשות'), findsOneWidget);
    await t.tap(find.text('עדכנו')); expect(st.calls, contains('scan'));
    st..busy = true..notifyListeners(); await t.pumpAndSettle(); expect(find.textContaining('תמונות חדשות'), findsNothing);
  });

  testWidgets('results: no new-photos row when nothing is new', (t) async {
    phoneView(t); final st = demo(Stage.results)..newCount = 0; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.textContaining('תמונות חדשות'), findsNothing); expect(find.text('עדכנו'), findsNothing);
  });

  testWidgets('years: full rescan asks first; cancel does nothing, confirm resets the cache', (t) async {
    phoneView(t); final st = demo(Stage.years); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await toReset(t); await t.tap(find.text('סריקה מלאה מחדש')); await t.pumpAndSettle();
    expect(find.text('לסרוק הכול מחדש?'), findsOneWidget); expect(find.text('כל תוצאות הסריקה שנשמרו במכשיר יימחקו. אחר כך בוחרים שנים וסורקים מחדש.'), findsOneWidget);
    await t.tap(find.text('ביטול')); await t.pumpAndSettle(); expect(find.text('לסרוק הכול מחדש?'), findsNothing); expect(st.calls, isEmpty);
    await t.tap(find.text('סריקה מלאה מחדש')); await t.pumpAndSettle(); await t.tap(find.text('מחקו')); await t.pumpAndSettle();
    expect(st.calls, ['resetCache']); expect(find.text('לסרוק הכול מחדש?'), findsNothing);
  });

  test('yearSince: newest created among the analysed photos of the year, 0 when none', () {
    final y = <PhotoRef>[(id: 'demo-a', created: 100), (id: 'demo-b', created: 300), (id: 'demo-c', created: 200)];
    expect(yearSince(y, {}), 0); expect(yearSince(y, {'demo-a', 'demo-c'}), 200); expect(yearSince(y, {'demo-a', 'demo-b', 'demo-x'}), 300);
    expect(countNew(photos: y, analyzed: {'demo-a'}, since: yearSince(y, {'demo-a'})), 2);
  });

  test('restorePicks: keeps order and obj, recomputes the score, skips picks without a rank and empty years', () async {
    final c = ScanCache(''), pk = shortKey('demo-prompt'), s = [for (int i = 0; i < 4; i++) demoShot(i, 2024)], byId = {for (final x in s) x.a.id: x};
    c.putRank('demo-0', RankRec(p: pk, score: 80, faces: 1, smile: 90, eyes: 70, caption: 'כיתוב לדוגמה'));
    c.putRank('demo-1', RankRec(p: pk, score: 60, faces: 0));
    final last = LastRun([2024, 2023], {2024: [LastPick('demo-1', 'u/demo/1.jpg', 1000), LastPick('demo-0'), LastPick('demo-2')], 2023: [LastPick('demo-2')]});
    final r = await restorePicks(last, byId, c, pk, (x) async => demoPng(1), now: 2000);
    expect(r.keys, [2024]); expect([for (final p in r[2024]!) p.s.a.id], ['demo-1', 'demo-0']);
    expect(r[2024]![0].obj, 'u/demo/1.jpg'); expect(r[2024]![1].obj, isNull); expect(r[2024]![1].r.caption, 'כיתוב לדוגמה'); expect(r[2024]![1].r.match, 0);
    expect(r[2024]![1].score, finalScore(agentScore: 80, agentSmile: 90, agentEyes: 70, devSmile: s[0].smile, devEyes: s[0].eyes, hasFaces: true));
    expect(r[2024]![0].score, finalScore(agentScore: 60, agentSmile: null, agentEyes: null, devSmile: s[1].smile, devEyes: s[1].eyes, hasFaces: true));
  });

  // Whole-app checks: every stage x tab at the smallest and a common phone, at text scale 1 and 1.3.
  for (final size in const [Size(320, 568), Size(390, 844)]) for (final scale in const [1.0, 1.3]) {
    testWidgets('no overflow at $size x$scale', (t) async {
      phoneView(t, size: size);
      for (final s in Stage.values) for (final tab in [0, 1, 2, 3]) {
        if (s == Stage.login && tab != 0) continue;
        await t.pumpWidget(host(demo(s, tab: tab), size: size, textScale: scale, reduce: true)); await t.pumpAndSettle(); expect(t.takeException(), isNull, reason: '$s tab $tab');
      }
      await t.pumpWidget(host(demo(Stage.results)..newCount = 1234, size: size, textScale: scale, reduce: true)); await t.pumpAndSettle(); expect(t.takeException(), isNull, reason: 'new-photos row');
      await t.pumpWidget(host(demo(Stage.years), size: size, textScale: scale, reduce: true)); await t.pumpAndSettle();
      await toReset(t); expect(t.takeException(), isNull, reason: 'years scrolled to the end'); await t.tap(find.text('סריקה מלאה מחדש')); await t.pumpAndSettle(); expect(t.takeException(), isNull, reason: 'rescan dialog');
    });
  }

  testWidgets('people screen, merge dialog and the new rows do not overflow at 320x568 x1.3; nothing animates under reduced motion', (t) async {
    const sz = Size(320, 568); phoneView(t, size: sz);
    final st = demo(Stage.faces); await t.pumpWidget(host(st, size: sz, textScale: 1.3, reduce: true)); await t.pumpAndSettle(); expect(t.takeException(), isNull, reason: 'people screen');
    await t.tap(cell(0)); await t.tap(cell(1)); await t.pumpAndSettle(); expect(t.hasRunningAnimations, isFalse, reason: 'marking under reduced motion');
    st..busy = true..msg = 'מסדר מחדש את האנשים לפי הרגישות שנבחרה...'..notifyListeners(); await t.pumpAndSettle(); expect(t.takeException(), isNull, reason: 'people screen busy');
    st..busy = false..msg = ''..notifyListeners(); await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('איחוד'), 120, scrollable: find.descendant(of: find.byKey(const ValueKey('people-list')), matching: find.byType(Scrollable)).first); await t.pumpAndSettle(); expect(t.takeException(), isNull, reason: 'people screen scrolled');
    await t.tap(find.text('איחוד')); await t.pumpAndSettle(); expect(find.text('לאחד את 2 האנשים שסומנו לאדם אחד?'), findsOneWidget); expect(t.takeException(), isNull, reason: 'merge dialog');
    await t.tap(find.text('ביטול')); await t.pumpAndSettle(); await t.pumpWidget(const SizedBox());
    final y = demo(Stage.years); y.people..on = true..choose({for (final p in y.people.shown()) p.id}); await t.pumpWidget(host(y, size: sz, textScale: 1.3, reduce: true)); await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(const ValueKey('people-row')), 200, scrollable: find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)).first); await t.pumpAndSettle(); expect(t.takeException(), isNull, reason: 'years people row');
    final r = demo(Stage.results)..demoScanned = 240..demoTotal = 1459..picksFiltered = true; r.people..on = true..choose({for (final p in r.people.shown()) p.id});
    await t.pumpWidget(host(r, size: sz, textScale: 1.3, reduce: true)); await t.pumpAndSettle(); expect(find.text('נסרקו 240 מתוך 1459 תמונות'), findsOneWidget); expect(t.takeException(), isNull, reason: 'results people and scan rows');
    await t.drag(find.byKey(const ValueKey('hero-2024')), const Offset(0, -160)); await t.pumpAndSettle(); await t.tap(badge()); await t.pumpAndSettle(); expect(find.text('מי בתמונה'), findsOneWidget); expect(t.takeException(), isNull, reason: 'reason screen people');
  });

  testWidgets('reduced motion: nothing keeps animating on any screen', (t) async {
    phoneView(t);
    for (final s in Stage.values) for (final tab in [0, 1, 2, 3]) {
      if (s == Stage.login && tab != 0) continue;
      await t.pumpWidget(host(demo(s, tab: tab), reduce: true)); await t.pumpAndSettle(); expect(t.hasRunningAnimations, isFalse, reason: '$s tab $tab');
    }
  });

  // ---- Final-review fix wave.
  /// Colour a Text actually paints with: its own style merged over the inherited DefaultTextStyle.
  Color? ink(WidgetTester t, Finder f) { final e = t.element(f); return DefaultTextStyle.of(e).style.merge((e.widget as Text).style).color; }

  testWidgets('fix 1: a page animating out keeps the text colour of its own surface', (t) async {
    phoneView(t); final st = demo(Stage.results, tab: 1); await t.pumpWidget(host(st)); await t.pump(const Duration(seconds: 1));
    expect(ink(t, find.text('האלבום שלי · 9')), kPaper);
    st.setTab(2); await t.pump(); await t.pump(const Duration(milliseconds: 150));
    expect(find.text('האלבום שלי · 9'), findsOneWidget); expect(ink(t, find.text('האלבום שלי · 9')), kPaper); expect(ink(t, find.textContaining('כריכה +')), kInk);
    final lg = demo(Stage.login); await t.pumpWidget(host(lg)); await t.pump(const Duration(seconds: 1));
    lg..stage = Stage.years..token = 'x'..notifyListeners(); await t.pump(); await t.pump(const Duration(milliseconds: 150));
    expect(find.text('הספר הכי יפה,'), findsOneWidget); expect(ink(t, find.text('הספר הכי יפה,')), kInk); expect(ink(t, find.text('בחרו שנים')), kPaper);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('fix 2: the nav is solid ink on light surfaces and glass on dark ones', (t) async {
    phoneView(t); final st = demo(Stage.results, tab: 2); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    Color bg() => (t.widget<AnimatedContainer>(find.byKey(const ValueKey('nav-bg'))).decoration as BoxDecoration).color!;
    expect(bg(), kInk); expect(ink(t, find.text('אלבום')), kPaper.withValues(alpha: 0.7));
    st.setTab(3); await t.pumpAndSettle(); expect(bg(), kInk);
    st.setTab(1); await t.pumpAndSettle(); expect(bg().a, lessThan(1)); expect(find.descendant(of: find.byType(GlassNav), matching: find.byType(BackdropFilter)), findsOneWidget);
  });

  testWidgets('the nav marks every tab the same way: one pill under the selected tab', (t) async {
    phoneView(t); final st = demo(Stage.results, tab: 0); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    const labels = ['סריקה', 'אלבום', 'ספר', 'עגלה'];
    Finder lab(String l) => find.descendant(of: find.byType(GlassNav), matching: find.text(l));
    for (int i = 0; i < 4; i++) {
      st.setTab(i); await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('nav-pill')), findsOneWidget);
      final pill = t.getRect(find.byKey(const ValueKey('nav-pill')));
      for (int j = 0; j < 4; j++) {
        expect(ink(t, lab(labels[j])), j == i ? kInk : kPaper.withValues(alpha: 0.7), reason: 'tab $i label $j');
        expect(pill.contains(t.getCenter(lab(labels[j]))), j == i, reason: 'tab $i pill over $j');
      }
    }
  });

  testWidgets('fix 3: over a pure white cover the text block of the scan screen sits on a scrim of at least 0.6', (t) async {
    final white = Uint8List.fromList(img.encodePng(img.fill(img.Image(width: 120, height: 160), color: img.ColorRgb8(255, 255, 255))));
    const ch = MethodChannel('com.fluttercandies/photo_manager'); final mm = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    mm.setMockMethodCallHandler(ch, (c) async => c.method == 'getThumb' ? white : null); addTearDown(() => mm.setMockMethodCallHandler(ch, null));
    for (final sz in const [Size(390, 844), Size(320, 568)]) for (final s in const [Stage.scanning, Stage.ranking]) {
      phoneView(t, size: sz); final st = demo(Stage.years); await t.pumpWidget(host(st, size: sz, reduce: true)); await t.pumpAndSettle();
      st..stage = s..msg = 'מנתח 2024'..notifyListeners(); await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('bg-2024')), findsOneWidget);
      List<Color> cols(String k) => ((t.widget<DecoratedBox>(find.byKey(ValueKey(k))).decoration as BoxDecoration).gradient as LinearGradient).colors;
      expect(cols('prog-scrim').every((c) => c.a >= 0.6), isTrue, reason: '$sz $s');
      final sr = t.getRect(find.byKey(const ValueKey('prog-scrim'))), tr = t.getRect(find.byKey(const ValueKey('prog-text')));
      expect(sr.top <= tr.top && sr.bottom >= tr.bottom && sr.left <= tr.left && sr.right >= tr.right, isTrue, reason: '$sz $s: $sr vs $tr');
      // Header and story bars: the top scrim starts at 0.6 or more.
      expect(cols('prog-top').first.a, greaterThanOrEqualTo(0.6));
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('fix 4: years content fades out above the pinned buttons and scrolls clear of the fade', (t) async {
    phoneView(t); final st = demo(Stage.years); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    final f = find.byKey(const ValueKey('years-fade')); expect(f, findsOneWidget);
    final g = (t.widget<DecoratedBox>(f).decoration as BoxDecoration).gradient as LinearGradient; expect(g.colors.first.a, 0); expect(g.colors.last, kInk);
    expect(t.getRect(f).bottom, lessThanOrEqualTo(t.getRect(find.text('סריקה אוטומטית של כל הגלריה')).top));
    await t.drag(find.text('2023'), const Offset(0, -3000)); await t.pumpAndSettle();
    expect(t.getRect(find.ancestor(of: find.text('סינון לפי אנשים'), matching: find.byType(Panel))).bottom, lessThanOrEqualTo(t.getRect(f).top));
  });

  testWidgets('fix 5: the progress track follows the surface', (t) async {
    phoneView(t); final st = demo(Stage.years)..busy = true; await t.pumpWidget(host(st, reduce: true)); await t.pump();
    Color? track() => ProgressIndicatorTheme.of(t.element(find.byType(LinearProgressIndicator).first)).linearTrackColor;
    expect(track(), kPaper.withValues(alpha: 0.18));
    final b = demo(Stage.results, tab: 2)..pdfBusy = true; await t.pumpWidget(host(b, reduce: true)); await t.pump(); expect(track(), kInk.withValues(alpha: 0.12));
  });

  testWidgets('fix 6: LayoutThumb follows the system (radius, border, label)', (t) async {
    Widget one(bool sel) => MaterialApp(theme: buildTheme(), home: Material(child: Center(child: SizedBox(width: 100, height: 140, child: LayoutThumb(layout: kLayouts.first, aspect: 0.7, selected: sel, onTap: () {})))));
    for (final sel in [false, true]) {
      await t.pumpWidget(one(sel));
      final d = t.widget<Container>(find.descendant(of: find.byType(LayoutThumb), matching: find.byType(Container)).first).decoration as BoxDecoration;
      expect((d.borderRadius as BorderRadius).topLeft.x, greaterThanOrEqualTo(14)); final side = (d.border as Border).top;
      expect(side.width, greaterThanOrEqualTo(1.5)); expect(side.color, sel ? kInk : isNot(Colors.black12));
      final l = t.widget<Text>(find.text(kLayouts.first.name)).style!; expect(l.fontFamily, 'Heebo'); expect(l.fontSize, greaterThanOrEqualTo(12));
    }
  });

  testWidgets('fix 7: tapping a pick while two results pages cross-fade opens the reason screen without a hero clash', (t) async {
    phoneView(t); final st = demo(Stage.results); await t.pumpWidget(host(st)); await t.pump(const Duration(seconds: 1));
    st.setTab(1); await t.pump(); await t.pump(const Duration(milliseconds: 100)); st.setTab(0); await t.pump(); await t.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('hero-2024')), findsNWidgets(2));
    await t.tap(find.descendant(of: find.byType(ScoreBadge), matching: find.byType(Text)).hitTestable().first);
    for (int i = 0; i < 10; i++) { await t.pump(const Duration(milliseconds: 100)); }
    expect(t.takeException(), isNull); expect(find.text('למה נבחרה?'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('fix 8: the last rail scrolls fully clear of the pinned block, which fades in above the buttons', (t) async {
    for (final sz in const [Size(390, 844), Size(320, 568)]) for (final up in [false, true]) {
      phoneView(t, size: sz); final st = demo(Stage.results); if (up) { st.upMsg = 'ההעלאה נכשלה, נסו שוב'; }
      await t.pumpWidget(host(st, size: sz, reduce: true)); await t.pumpAndSettle();
      final f = find.byKey(const ValueKey('res-fade')); expect(f, findsOneWidget);
      expect(t.getRect(f).top, lessThan(t.getRect(find.text('העלו את הנבחרות')).top - 24));
      await t.drag(find.byKey(const ValueKey('hero-2024')), const Offset(0, -4000)); await t.pumpAndSettle();
      expect(t.getRect(find.text('שקיעה על החוף')).bottom, lessThanOrEqualTo(t.getRect(f).top - 16), reason: '$sz up=$up');
    }
  });

  test('no English UI strings were added', () {
    const allow = ['ML Kit', 'Cloud Storage', 'v0.11.2 (16)', 'SmileyON', 'smiley', 'Google', 'Gemini', 'Heebo', 'Fredoka', 'PDF', 'A4', 'ON'];
    final ctx = RegExp(r'''\b(Text|TextSpan|text|label|tooltip|hintText|labelText|helperText|semanticsLabel|semanticLabel|barrierLabel|title)\s*[:(]\s*(const\s+)?(?=['"])''');
    // The literal starting at [i] with every interpolation (${...} and $name) removed.
    String lit(String s, int i) {
      final q = s[i], b = StringBuffer(); int j = i + 1;
      while (j < s.length && s[j] != q) {
        if (s[j] == r'\') { j += 2; continue; }
        if (s.startsWith(r'${', j)) { int d = 0; j++; do { if (s[j] == '{') d++; if (s[j] == '}') d--; j++; } while (d > 0 && j < s.length); continue; }
        if (s[j] == r'$') { j++; while (j < s.length && RegExp(r'\w').hasMatch(s[j])) { j++; } continue; }
        b.write(s[j]); j++;
      }
      return b.toString();
    }
    final bad = <String>[]; int n = 0;
    for (final f in const ['lib/main.dart', 'lib/ui.dart']) {
      final src = File(f).readAsStringSync();
      for (final m in ctx.allMatches(src)) {
        n++; var rest = lit(src, m.end); for (final a in allow) { rest = rest.replaceAll(a, ''); }
        if (RegExp(r'[A-Za-z]{3,}').hasMatch(rest)) bad.add('$f: ${lit(src, m.end)}');
      }
    }
    expect(n, greaterThan(40)); expect(bad, isEmpty);
  });
}

/// The real AppState sign-in logic (SharedPreferences mocked); only gallery, album, upload and browser calls are recorded instead of run.
/// init whose pre-decision step throws (demo); with [welcomedFirst] it throws after the stored flag was read.
class _Failing extends _Signin {
  final bool welcomedFirst; _Failing({this.welcomedFirst = false});
  @override Future<void> prepare() async { if (welcomedFirst) welcomed = true; throw Exception('demo: a plugin failed'); }
}

class _Signin extends AppState {
  final List<String> calls = [];
  @override Future<void> loadYears() async => calls.add('loadYears');
  @override Future<void> uploadPicks() async => calls.add('uploadPicks');
  @override Future<void> openSignin() async => calls.add('openSignin');
  @override Future<void> loadAlbum() async => calls.add('loadAlbum');
}

/// Real personCovers over demo crops: the crop of a cover is one byte, the number of its photo (demo-N).
class _Crops extends AppState { int crops = 0; @override Future<Uint8List?> coverCrop(Shot s, List<double> b) async { crops++; return Uint8List.fromList([int.parse(s.a.id.substring(5))]); } }

/// The real automatic run whose scan is refused (another run holds the guard); upload recorded, never run.
class _AutoRefused extends AppState {
  final List<String> calls = [];
  @override Future<bool> scanAll() async { calls.add('scanAll'); return false; }
  @override Future<void> uploadPicks() async => calls.add('uploadPicks');
}

/// The real skipPeople, with a toggle save that waits for [gate]; ranking recorded, never run.
class _SlowToggle extends AppState {
  final List<String> calls = []; final Completer<void> gate = Completer();
  @override Future<void> setUsePeople(bool v) async { calls.add('setUsePeople'); people.on = v; await gate.future; }
  @override Future<void> rank() async => calls.add('rank');
}

/// The real automatic run; uploads recorded, never run.
class _AutoUpload extends AppState { final List<String> calls = []; @override Future<void> uploadPicks() async => calls.add('uploadPicks'); }

/// A scan cache whose save fails (demo: as a full disk would).
class _BadSave extends ScanCache { _BadSave() : super(''); @override Future<void> save() async => throw const FileSystemException('demo: disk full'); }

/// A scan cache whose clear fails (demo).
class _BadClear extends ScanCache { _BadClear() : super(''); @override Future<void> clear() async => throw const FileSystemException('demo: cannot delete'); }

/// DEMO state whose face crops never load (a missing cover must show the neutral circle).
class _NoCovers extends DemoState { @override Future<Map<String, Uint8List>> personCovers(List<Person> ps) async => const {}; }
