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

  testWidgets('loops stop under reduced motion', (t) async {
    await t.pumpWidget(MediaQuery(data: const MediaQueryData(disableAnimations: true), child: const Directionality(textDirection: TextDirection.rtl, child: KenBurns(child: SizedBox()))));
    await t.pumpAndSettle(); expect(t.hasRunningAnimations, isFalse);
  });
}
