import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smileyon_app/book.dart';
import 'package:smileyon_app/main.dart';
import 'package:smileyon_app/pages.dart';
import 'package:smileyon_app/ui.dart';
import 'demo.dart';

// Demo data only: fictional object names, captions and painted demo photos.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // Demo state on the book tab; the first album photos are tied to the 2024 demo picks, so they carry an agent caption.
  DemoState book() { final st = demo(Stage.results, tab: 2); for (int i = 0; i < 3; i++) { st.results[2024]![i].obj = st.album[i]; } return st; }

  group('stored captions', () {
    test('caps round-trip through save and load', () async {
      final a = BookCfg()..caps['u/demo/1.jpg'] = 'כיתוב הדגמה'; await a.save();
      final b = BookCfg(); await b.load(); expect(b.caps, {'u/demo/1.jpg': 'כיתוב הדגמה'});
    });
    test('corrupt b_caps loads as empty, other settings still load', () async {
      for (final bad in ['{oops', '[1,2]', '{"a":5}', '"x"', '']) {
        SharedPreferences.setMockInitialValues({'b_caps': bad, 'b_title': 'ספר הדגמה'});
        final b = BookCfg(); await b.load(); expect(b.caps, isEmpty, reason: bad); expect(b.title, 'ספר הדגמה');
      }
    });
    test('captionFor: customer text wins, null restores the agent caption, empty stays empty', () async {
      final st = book(), o = st.album[0]; final agent = st.agentCaption(o);
      expect(agent, 'צחוק של בוקר'); expect(st.captionFor(o), agent);
      await st.setCaption(o, '  טקסט של הלקוח  '); expect(st.captionFor(o), 'טקסט של הלקוח');
      await st.setCaption(o, ''); expect(st.captionFor(o), '');
      await st.setCaption(o, null); expect(st.captionFor(o), agent);
    });
    test('a saved caption survives a restart', () async {
      final st = book(), o = st.album[0]; await st.setCaption(o, 'טקסט של הלקוח');
      final b = BookCfg(); await b.load(); expect(b.caps[o], 'טקסט של הלקוח');
    });
    test('setCaption notifies', () async {
      final st = book(); int n = 0; st.addListener(() => n++); await st.setCaption(st.album[0], 'א'); expect(n, greaterThan(0));
    });
    test('logout clears the customer captions', () async {
      final st = AppState()..token = 'demo-token'; await st.setCaption('demo/photo_0.jpg', 'טקסט של הלקוח');
      await st.logout(); expect(st.book.caps, isEmpty);
      final b = BookCfg(); await b.load(); expect(b.caps, isEmpty);
    });
  });

  group('caption pencil', () {
    setUpAll(loadFonts);
    // Book tab at page 1 with the given layout; the demo cart holds album photos 0 and 1.
    Future<DemoState> open(WidgetTester t, String layout, {void Function(DemoState)? prep}) async {
      phoneView(t); final st = book()..book.pageLayouts = [layout]; prep?.call(st);
      await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
      await t.drag(find.byType(PageView), const Offset(320, 0)); await t.pumpAndSettle();
      return st;
    }
    Future<void> save(WidgetTester t, String text) async { await t.enterText(find.byKey(const ValueKey('cap-field')), text); await t.pump(); await t.tap(find.text('שמירה')); await t.pumpAndSettle(); }

    test('captionFits', () {
      final s = layoutById('pp-02-photo-cap-bottom')!.slots.last; const a = 210 / 297;
      expect(captionFits('', s, a), isTrue); expect(captionFits('יום כיף בים', s, a), isTrue);
      expect(captionFits('א\nב\nג\nד', s, a), isTrue); expect(captionFits('א\nב\nג\nד\nה', s, a), isFalse);
      expect(captionFits('מילה ' * 80, s, a), isFalse);
      expect(() => captionFits('א' * 300, s, a), returnsNormally); expect(() => captionFits('Demo טקסט mixed 123', s, a), returnsNormally);
      final thin = layoutById('pp-08-alternate-2')!.slots[1]; // 12% of the page height: fewer lines fit than in the 25% slot
      expect(captionFits('א\nב\nג\nד', thin, a), isFalse);
    });
    testWidgets('pencil edits the caption and the original comes back', (t) async {
      final st = await open(t, 'pp-02-photo-cap-bottom'), o = st.album[0];
      expect(find.byIcon(Icons.edit_rounded), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('cap-edit-0'))); await t.pumpAndSettle();
      expect(find.text('כיתוב לתמונה'), findsOneWidget); expect(find.text('חזרה לכיתוב המקורי'), findsNothing);
      expect(t.widget<TextField>(find.byKey(const ValueKey('cap-field'))).controller!.text, 'צחוק של בוקר');
      await save(t, 'טקסט של הלקוח');
      expect(find.text('כיתוב לתמונה'), findsNothing); expect(st.captionFor(o), 'טקסט של הלקוח');
      expect(t.widgetList<CustomPaint>(find.byType(CustomPaint)).any((c) => c.painter is CaptionPainter && (c.painter as CaptionPainter).text == 'טקסט של הלקוח'), isTrue, reason: 'the page shows the new text');
      await t.tap(find.byKey(const ValueKey('cap-edit-0'))); await t.pumpAndSettle();
      await t.tap(find.text('חזרה לכיתוב המקורי')); await t.pumpAndSettle();
      expect(st.book.caps.containsKey(o), isFalse); expect(st.captionFor(o), 'צחוק של בוקר'); expect(t.takeException(), isNull);
    });
    testWidgets('too long: message shown, save disabled', (t) async {
      final st = await open(t, 'pp-02-photo-cap-bottom');
      await t.tap(find.byKey(const ValueKey('cap-edit-0'))); await t.pumpAndSettle();
      expect(find.text('הטקסט ארוך מדי למקום הזה'), findsNothing);
      await t.enterText(find.byKey(const ValueKey('cap-field')), 'א\nב\nג\nד\nה'); await t.pump();
      expect(find.text('הטקסט ארוך מדי למקום הזה'), findsOneWidget);
      expect(t.widget<BrandButton>(find.widgetWithText(BrandButton, 'שמירה')).onTap, isNull);
      await t.tap(find.text('שמירה'), warnIfMissed: false); await t.pumpAndSettle(); expect(st.book.caps, isEmpty);
    });
    testWidgets('empty caption shows the placeholder, and it can be filled', (t) async {
      final st = await open(t, 'pp-02-photo-cap-bottom', prep: (s) => s.book.caps[s.album[0]] = '');
      expect(find.text('הוסיפו כיתוב'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('cap-edit-0'))); await t.pumpAndSettle(); await save(t, 'יום בים');
      expect(find.text('הוסיפו כיתוב'), findsNothing); expect(st.captionFor(st.album[0]), 'יום בים');
    });
    testWidgets('two captions on a page: each pencil edits its own photo', (t) async {
      final st = await open(t, 'pp-08-alternate-2');
      expect(find.byKey(const ValueKey('cap-edit-0')), findsOneWidget); expect(find.byKey(const ValueKey('cap-edit-1')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('cap-edit-1'))); await t.pumpAndSettle(); await save(t, 'השני');
      expect(st.captionFor(st.album[1]), 'השני'); expect(st.book.caps.containsKey(st.album[0]), isFalse);
    });
    testWidgets('the sheet stays above the keyboard', (t) async {
      await open(t, 'pp-02-photo-cap-bottom');
      await t.tap(find.byKey(const ValueKey('cap-edit-0'))); await t.pumpAndSettle();
      final before = t.getBottomLeft(find.text('שמירה')).dy;
      t.view.viewInsets = const FakeViewPadding(bottom: 300); addTearDown(t.view.resetViewInsets); await t.pumpAndSettle();
      expect(t.getBottomLeft(find.text('שמירה')).dy, lessThanOrEqualTo(844 - 300)); expect(t.getBottomLeft(find.text('שמירה')).dy, lessThan(before)); expect(t.takeException(), isNull);
    });
    test('screen and print captions share one style, in the bundled Hebrew font', () {
      final st = captionStyle(34); expect(st.fontFamily, 'Heebo'); expect(st.fontSize, 34); expect(st.height, 1.25);
    });
    test('the PDF path draws no pencil and no placeholder', () {
      final src = File('lib/book.dart').readAsStringSync();
      expect(src.contains('הוסיפו כיתוב'), isFalse); expect(src.contains('Icons.edit'), isFalse);
    });
  });
}
