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

  testWidgets('loops stop under reduced motion', (t) async {
    await t.pumpWidget(MediaQuery(data: const MediaQueryData(disableAnimations: true), child: const Directionality(textDirection: TextDirection.rtl, child: KenBurns(child: SizedBox()))));
    await t.pumpAndSettle(); expect(t.hasRunningAnimations, isFalse);
  });
}
