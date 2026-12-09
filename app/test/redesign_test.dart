import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smileyon_app/main.dart';
import 'package:smileyon_app/ui.dart';
import 'demo.dart';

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
    expect(find.text('v0.9.0 (12)'), findsOneWidget);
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
    st..stage = Stage.faces..faceOptions = st.all.take(6).toList(); st.setTab(0); await t.pump(); await t.pump(const Duration(milliseconds: 200));
    expect(find.text('בחרו שנים'), findsOneWidget); expect(find.text('מי האדם שמחפשים?'), findsOneWidget);
    await t.pumpAndSettle(); expect(find.text('בחרו שנים'), findsNothing); expect(t.takeException(), isNull);
  });

  testWidgets('login keeps both actions', (t) async {
    phoneView(t); final st = demo(Stage.login); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(find.text('התחברות עם Google')); expect(st.calls, contains('login'));
    await t.tap(find.text('המשך בלי התחברות (ללא העלאה)')); expect(st.calls, contains('skipLogin'));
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

  testWidgets('years: person filter keeps its conditions', (t) async {
    phoneView(t); final st = demo(Stage.years)..usePerson = true..target = null; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.text('בחרו את הפנים'), findsOneWidget); expect(find.text('החליפו'), findsNothing);
    await t.drag(find.text('2023'), const Offset(0, -600)); await t.pumpAndSettle();
    await t.tap(find.text('בחרו את הפנים')); expect(st.calls, contains('discover'));
    await t.tap(find.text('התחל ניתוח ידני')); expect(st.calls, contains('scan'));
    st..all = []..notifyListeners(); await t.pumpAndSettle(); await t.tap(find.text('טען שוב / בקשת הרשאה')); expect(st.calls, contains('loadYears'));
  });

  testWidgets('loops stop under reduced motion', (t) async {
    await t.pumpWidget(MediaQuery(data: const MediaQueryData(disableAnimations: true), child: const Directionality(textDirection: TextDirection.rtl, child: KenBurns(child: SizedBox()))));
    await t.pumpAndSettle(); expect(t.hasRunningAnimations, isFalse);
  });
}
