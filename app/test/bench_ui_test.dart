import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smileyon_app/analyzer.dart';
import 'package:smileyon_app/bench.dart';
import 'package:smileyon_app/bench_ui.dart';
import 'package:smileyon_app/main.dart';
import 'package:smileyon_app/ui.dart';
import 'demo.dart';

// Demo data only: fictional painted images (demoPng), fictional asset ids.

/// A Bench whose state the test sets by hand; every action only records itself in [calls]. Nothing reads or writes a file unless a test writes run files into [priv].
class FakeBench extends Bench {
  FakeBench([Directory? d]) : super(priv: d ?? Directory('/nonexistent-bench-test'), pub: null, full: () async => true, list: () async => [], log: (_) {});
  final List<String> calls = [];
  List<String>? fakeSample = [for (var i = 0; i < 200; i++) 'demo-s$i'];
  List<String> fin = []; bool p1 = false;
  List<({int photo, int face, List<double> box})> disp = [];
  final List<({int photo, int face, List<double> box})> _answered = [];
  /// What prepare leaves in msg (and then no sample).
  String? prepFail;
  @override List<String>? get sample => fakeSample;
  @override List<String> get finished => fin;
  @override bool get phase1Done => p1;
  @override List<({int photo, int face, List<double> box})> disputes() => [...disp];
  @override Future<bool> prepare() async { calls.add('prepare'); await Future<void>.delayed(Duration.zero); if (prepFail != null) { msg = prepFail!; fakeSample = null; } notifyListeners(); return fakeSample != null; }
  @override Future<void> runQueue(int phase) async => calls.add('run:$phase');
  @override void stop() => calls.add('stop');
  @override Future<void> mark(int photo, List<double> box, String v) async { calls.add('mark:$photo:${box.join(',')}:$v'); _answered.add(disp.removeAt(0)); notifyListeners(); }
  @override Future<void> unmarkLast() async { calls.add('undo'); if (_answered.isNotEmpty) disp.insert(0, _answered.removeLast()); notifyListeners(); }
  @override Future<void> setBest(int px) async { calls.add('best:$px'); bestPx = px; notifyListeners(); }
  @override Future<void> writeExport() async => calls.add('export');
}

/// The fictional crop and whole photo of the marking screen (painted colour PNGs), recorded by asset id.
final List<String> cropCalls = [];
Future<Uint8List?> fakeCrop(String id, List<double> b) async { cropCalls.add(id); return demoPng(id.length, w: 40, h: 40); }
Future<({Uint8List bytes, double ratio})?> fakePhoto(String id) async => (bytes: demoPng(id.length + 1, w: 80, h: 60), ratio: 4 / 3);

Widget hostScreen(Widget w) => MaterialApp(debugShowCheckedModeBanner: false, locale: const Locale('he'), theme: buildTheme(),
    builder: (c, x) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: true), child: Directionality(textDirection: TextDirection.rtl, child: x!)), home: w);

/// A real AppState whose gallery and analysis are only recorded (startScan must not reach them while a benchmark runs).
class _ScanProbe extends AppState {
  _ScanProbe() { ready = true; }
  final List<String> calls = [];
  @override Future<({bool access, bool full})> askGallery() async { calls.add('ask'); return (access: true, full: true); }
  @override Future<List<Shot>> listGallery() async { calls.add('list'); return [for (var i = 0; i < 3; i++) demoShot(i, 2024)]; }
  @override Future<bool> analyzeShot(Shot s) async { calls.add('analyze'); return true; }
  @override Future<void> keepAwake(bool on) async => calls.add('awake:$on');
  @override Future<void> rankStep() async => calls.add('rank');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  setUp(() { SharedPreferences.setMockInitialValues({}); cropCalls.clear(); });

  test('Bench.enabled is the negation of kReleaseMode', () { expect(Bench.enabled, !kReleaseMode); });

  testWidgets('long press on the version label opens the benchmark screen; a scan in progress blocks it', (t) async {
    phoneView(t); final fb = FakeBench(); final st = demo(Stage.years)..demoLive = false..bench = fb;
    await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('bench-open')), findsOneWidget);
    await t.longPress(find.byKey(const ValueKey('bench-open'))); await t.pumpAndSettle();
    expect(find.text('מדידת מהירות הסריקה'), findsOneWidget); expect(find.text('המדגם: 200 תמונות'), findsOneWidget);
    Navigator.of(t.element(find.text('מדידת מהירות הסריקה'))).pop(); await t.pumpAndSettle();
    expect(find.text('מדידת מהירות הסריקה'), findsNothing);
    // a scan loop alive, then busy: the long press does nothing
    st..demoLive = true..notifyListeners(); await t.pump();
    await t.longPress(find.byKey(const ValueKey('bench-open'))); await t.pump(const Duration(milliseconds: 600)); expect(find.text('מדידת מהירות הסריקה'), findsNothing);
    st..demoLive = false..busy = true..notifyListeners(); await t.pump();
    await t.longPress(find.byKey(const ValueKey('bench-open'))); await t.pump(const Duration(milliseconds: 600)); expect(find.text('מדידת מהירות הסריקה'), findsNothing);
    st..busy = false..notifyListeners(); await t.pump(); await t.longPress(find.byKey(const ValueKey('bench-open'))); await t.pumpAndSettle(); expect(find.text('מדידת מהירות הסריקה'), findsOneWidget); // free again
  });

  testWidgets('phase 2 is disabled until a best size is chosen', (t) async {
    phoneView(t); final fb = FakeBench()..p1 = true..fin = [];
    await t.pumpWidget(hostScreen(BenchScreen(bench: fb))); await t.pumpAndSettle();
    expect(t.widget<BrandButton>(find.byKey(const ValueKey('bench-p2'))).onTap, isNull); expect(find.text('קודם סמנו פנים ובחרו גודל'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('bench-p2'))); expect(fb.calls, isNot(contains('run:2')));
    expect(t.widget<BrandButton>(find.byKey(const ValueKey('bench-p1'))).onTap, isNotNull);
    await t.tap(find.byKey(const ValueKey('bench-p1'))); expect(fb.calls, contains('run:1'));
    for (final px in kBenchSizes) { expect(find.byKey(ValueKey('bench-best-$px')), findsOneWidget); }
    await t.tap(find.byKey(const ValueKey('bench-best-1280'))); await t.pumpAndSettle(); expect(fb.calls, contains('best:1280'));
    expect(t.widget<BrandButton>(find.byKey(const ValueKey('bench-p2'))).onTap, isNotNull); expect(find.text('קודם סמנו פנים ובחרו גודל'), findsNothing);
    await t.tap(find.byKey(const ValueKey('bench-p2'))); expect(fb.calls, contains('run:2'));
    // a refused choice leaves its line on the screen
    fb..msg = kBenchLocked..notifyListeners(); await t.pumpAndSettle(); expect(find.text(kBenchLocked), findsOneWidget);
  });

  testWidgets('while a run is in progress: its position, the count, the cool-down, stop; back asks first', (t) async {
    phoneView(t); final fb = FakeBench()..running = true..runName = 's1280'..runPos = 3..runCnt = 8..done = 57..total = 200..cooling = true;
    await t.pumpWidget(hostScreen(Builder(builder: (c) => Center(child: TextButton(onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => BenchScreen(bench: fb))), child: const Text('פתחו'))))));
    await t.tap(find.text('פתחו')); await t.pumpAndSettle();
    expect(find.textContaining('הרצה 3 מתוך 8'), findsOneWidget); expect(find.text('נותחו 57 מתוך 200'), findsOneWidget); expect(find.text('ממתינים להתקררות'), findsOneWidget);
    expect(t.widget<BrandButton>(find.byKey(const ValueKey('bench-p1'))).onTap, isNull);
    await t.tap(find.byKey(const ValueKey('bench-stop'))); expect(fb.calls, contains('stop'));
    await t.binding.handlePopRoute(); await t.pumpAndSettle();
    expect(find.text('לעצור את המדידה?'), findsOneWidget);
    await t.tap(find.text('המשיכו')); await t.pumpAndSettle(); expect(find.text('מדידת מהירות הסריקה'), findsOneWidget);
    fb.calls.clear(); await t.binding.handlePopRoute(); await t.pumpAndSettle();
    await t.tap(find.widgetWithText(TextButton, 'עצרו')); await t.pumpAndSettle();
    expect(fb.calls, ['stop']); expect(find.text('מדידת מהירות הסריקה'), findsNothing);
  });

  test('the finished runs list their total time and seconds per photo', () async {
    final root = await Directory.systemTemp.createTemp('bench_ui_'); addTearDown(() => root.deleteSync(recursive: true)); await Directory('${root.path}/bench').create();
    await File('${root.path}/bench/ref-a.json').writeAsString(jsonEncode({'name': 'ref-a', 'wallMs': 600000, 'photos': List.filled(200, {})}));
    expect(await benchRunRows(FakeBench(root), ['ref-a', 's1536']), ['ref-a · 10.0 דקות · 3.0 שניות לתמונה', 's1536 · לא נקרא']);
  });

  testWidgets('marking: the three answers call mark with f, n, u and advance; undo goes back one', (t) async {
    phoneView(t);
    final fb = FakeBench()..disp = [(photo: 4, face: 0, box: [0.1, 0.1, 0.2, 0.2]), (photo: 9, face: 1, box: [0.5, 0.5, 0.6, 0.6]), (photo: 17, face: 0, box: [0.3, 0.3, 0.4, 0.4])];
    await t.pumpWidget(hostScreen(MarkScreen(bench: fb, crop: fakeCrop, photo: fakePhoto))); await t.pumpAndSettle();
    expect(find.text('1 מתוך 3'), findsOneWidget); expect(cropCalls.last, 'demo-s4');
    await t.tap(find.byKey(const ValueKey('mark-f'))); await t.pumpAndSettle();
    expect(fb.calls.last, 'mark:4:0.1,0.1,0.2,0.2:f'); expect(find.text('2 מתוך 3'), findsOneWidget); expect(cropCalls.last, 'demo-s9');
    await t.tap(find.byKey(const ValueKey('mark-n'))); await t.pumpAndSettle();
    expect(fb.calls.last, 'mark:9:0.5,0.5,0.6,0.6:n'); expect(find.text('3 מתוך 3'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('mark-undo'))); await t.pumpAndSettle();
    expect(fb.calls.last, 'undo'); expect(find.text('2 מתוך 3'), findsOneWidget); expect(cropCalls.last, 'demo-s9');
    await t.tap(find.byKey(const ValueKey('mark-u'))); await t.pumpAndSettle(); expect(fb.calls.last, 'mark:9:0.5,0.5,0.6,0.6:u');
    await t.tap(find.byKey(const ValueKey('mark-f'))); await t.pumpAndSettle();
    expect(find.text('אין עוד פנים לסימון'), findsOneWidget); expect(find.byKey(const ValueKey('mark-f')), findsNothing);
  });

  testWidgets('no Latin letters on either screen except run names and numbers', (t) async {
    phoneView(t); final latin = RegExp(r'[A-Za-z]'), names = [for (final r in kBenchRuns) r.name]..sort((a, b) => b.length.compareTo(a.length));
    void check() { for (final w in t.widgetList<Text>(find.byType(Text))) { var x = w.data ?? w.textSpan?.toPlainText() ?? ''; for (final n in names) { x = x.replaceAll(n, ''); } expect(latin.hasMatch(x), isFalse, reason: x); } }
    final screens = <Widget>[
      BenchScreen(bench: FakeBench()),
      BenchScreen(bench: FakeBench()..p1 = true..bestPx = 1536..fin = ['ref-a', 's1536']..msg = 'השלב הסתיים'),
      BenchScreen(bench: FakeBench()..running = true..runName = 'noquick-2048'..runPos = 5..runCnt = 8..done = 12..total = 200),
      BenchScreen(bench: FakeBench()..prepFail = kBenchTooFew),
      MarkScreen(bench: FakeBench()..disp = [(photo: 1, face: 0, box: [0.1, 0.1, 0.2, 0.2])], crop: fakeCrop, photo: fakePhoto),
      MarkScreen(bench: FakeBench(), crop: fakeCrop, photo: fakePhoto),
    ];
    for (final s in screens) { await t.pumpWidget(hostScreen(s)); await t.pumpAndSettle(); check(); }
  });

  testWidgets('under 200 photos and limited access show their Hebrew lines and start nothing', (t) async {
    phoneView(t);
    for (final why in [kBenchTooFew, kBenchNeedFull]) {
      final fb = FakeBench()..prepFail = why..fakeSample = null;
      await t.pumpWidget(hostScreen(BenchScreen(key: ValueKey(why), bench: fb))); await t.pumpAndSettle();
      expect(fb.calls, contains('prepare')); expect(find.text(why), findsOneWidget); expect(find.textContaining('המדגם:'), findsNothing);
      for (final k in ['bench-p1', 'bench-p2', 'bench-mark', 'bench-export']) { await t.tap(find.byKey(ValueKey(k))); await t.pumpAndSettle(); }
      expect(fb.calls, ['prepare'], reason: why);
    }
  });

  test('startScan does nothing while a benchmark runs', () async {
    final st = _ScanProbe()..stage = Stage.years; await st.loadYears(); st.calls.clear();
    final fb = FakeBench()..running = true; st.useBench(fb);
    await st.startScan('all'); await st.startScan('years');
    expect(st.calls, isEmpty); expect(st.job, isNull); expect(st.stage, Stage.years);
    // the screen is kept on while a run is in progress, released when it ends
    fb..running = false..notifyListeners(); fb..running = true..notifyListeners(); fb..running = false..notifyListeners();
    expect(st.calls, ['awake:true', 'awake:false']);
  });
}
