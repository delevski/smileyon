import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smileyon_app/analyzer.dart';
import 'package:smileyon_app/bench.dart';
import 'package:smileyon_app/bench_ui.dart';
import 'package:smileyon_app/cache.dart';
import 'package:smileyon_app/main.dart';
import 'package:smileyon_app/people.dart';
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
  /// Reads of [finished] and [phase1Done] (file checks in the real Bench).
  int reads = 0; bool fakeStopping = false; int preAnswered = 0;
  @override List<String> get finished { reads++; return fin; }
  @override bool get phase1Done { reads++; return p1; }
  @override bool get stopping => fakeStopping;
  @override int get answered => preAnswered + _answered.length;
  @override List<({int photo, int face, List<double> box})> disputes() => [...disp];
  @override Future<bool> prepare() async { calls.add('prepare'); await Future<void>.delayed(Duration.zero); if (prepFail != null) { msg = prepFail!; fakeSample = null; } notifyListeners(); return fakeSample != null; }
  @override Future<void> runQueue(int phase) async => calls.add('run:$phase');
  int? fakeMin;
  @override int? get sampleMin => fakeMin;
  @override Future<bool> newSample({int minShort = 2000}) async { calls.add('newsample:$minShort'); return true; }
  @override void stop([String why = '']) { calls.add('stop'); if (running) fakeStopping = true; notifyListeners(); }
  @override Future<void> mark(int photo, List<double> box, String v) async { calls.add('mark:$photo:${box.join(',')}:$v'); _answered.add(disp.removeAt(0)); notifyListeners(); }
  @override Future<void> unmarkLast() async { calls.add('undo'); if (_answered.isNotEmpty) disp.insert(0, _answered.removeLast()); notifyListeners(); }
  @override Future<void> setBest(int px) async { calls.add('best:$px'); bestPx = px; notifyListeners(); }
  @override Future<void> writeExport() async => calls.add('export');
  List<String> fakeForeign = [];
  @override List<String> get foreign => fakeForeign;
  @override bool get otherSample => fakeForeign.isNotEmpty;
}

/// The fictional crop and whole photo of the marking screen (painted colour PNGs), recorded by asset id.
final List<String> cropCalls = [];
/// Ids whose crop fails (null).
final Set<String> noCrop = {};
Future<Uint8List?> fakeCrop(String id, List<double> b) async { cropCalls.add(id); return noCrop.contains(id) ? null : demoPng(id.length, w: 40, h: 40); }
Future<({Uint8List bytes, double ratio})?> fakePhoto(String id) async => (bytes: demoPng(id.length + 1, w: 80, h: 60), ratio: 4 / 3);

Widget hostScreen(Widget w) => MaterialApp(debugShowCheckedModeBanner: false, locale: const Locale('he'), theme: buildTheme(),
    builder: (c, x) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: true), child: Directionality(textDirection: TextDirection.rtl, child: x!)), home: w);

/// A real AppState whose gallery and analysis are only recorded (startScan must not reach them while a benchmark runs).
class _ScanProbe extends AppState {
  _ScanProbe() { ready = true; }
  final List<String> calls = [];
  @override Future<({bool access, bool full})> askGallery() async { calls.add('ask'); return (access: true, full: true); }
  @override Future<List<Shot>> listGallery() async { calls.add('list'); return [for (var i = 0; i < 3; i++) demoShot(i, 2024)]; }
  @override Future<bool> analyzeShot(Shot s, {int slot = 0}) async { calls.add('analyze'); return true; }
  @override Future<void> keepAwake(bool on) async => calls.add('awake:$on');
  @override Future<void> rankStep() async => calls.add('rank');
  @override Future<void> rank() async => calls.add('rank');
}

/// The people-load state the benchmark screen is given.
class _People extends ChangeNotifier { bool done = true, ok = true; BenchPeople get bp => BenchPeople(this, () => done, () => ok); void set(bool d, bool o) { done = d; ok = o; notifyListeners(); } }

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  setUp(() { SharedPreferences.setMockInitialValues({}); cropCalls.clear(); noCrop.clear(); });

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

  testWidgets('phase 3 and the new large sample: buttons, confirmation dialog, sample line', (t) async {
    phoneView(t); final fb = FakeBench()..p1 = false..fin = [];
    await t.pumpWidget(hostScreen(BenchScreen(bench: fb))); await t.pumpAndSettle();
    expect(find.text('מדגם: 200 תמונות גדולות (צד קצר מ-2000 פיקסלים)'), findsNothing); expect(find.text('המדגם: 200 תמונות'), findsOneWidget);
    await t.ensureVisible(find.byKey(const ValueKey('bench-p3'))); expect(t.widget<BrandButton>(find.byKey(const ValueKey('bench-p3'))).onTap, isNotNull);
    await t.tap(find.byKey(const ValueKey('bench-p3'))); expect(fb.calls, contains('run:3'));
    await t.ensureVisible(find.byKey(const ValueKey('bench-newsample'))); await t.tap(find.byKey(const ValueKey('bench-newsample'))); await t.pumpAndSettle();
    expect(find.text('להחליף את המדגם? ההרצות הקיימות יישמרו בצד ולא ייכללו בייצוא'), findsOneWidget);
    await t.tap(find.text('ביטול')); await t.pumpAndSettle(); expect(fb.calls.where((c) => c.startsWith('newsample')), isEmpty);
    await t.tap(find.byKey(const ValueKey('bench-newsample'))); await t.pumpAndSettle(); await t.tap(find.text('החליפו')); await t.pumpAndSettle();
    expect(fb.calls, contains('newsample:2000'));
    fb.fakeMin = 2000; fb.notifyListeners(); await t.pumpAndSettle(); expect(find.text('מדגם: 200 תמונות גדולות (צד קצר מ-2000 פיקסלים)'), findsOneWidget);
    // during a run: the new-sample button is off, phase 3 is off too
    fb.running = true; fb.runPos = 1; fb.runCnt = 4; fb.runName = 'ref-a'; fb.total = 200; fb.notifyListeners(); await t.pumpAndSettle();
    expect(t.widget<BrandButton>(find.byKey(const ValueKey('bench-newsample'))).onTap, isNull); expect(t.widget<BrandButton>(find.byKey(const ValueKey('bench-p3'))).onTap, isNull);
  });

  testWidgets('while the sample is being replaced every action button is disabled and the line says so', (t) async {
    phoneView(t); final fb = FakeBench()..p1 = true..fin = []; fb.bestPx = 1280;
    await t.pumpWidget(hostScreen(BenchScreen(bench: fb))); await t.pumpAndSettle();
    fb.replacing = true; fb.notifyListeners(); await t.pumpAndSettle(); expect(find.text('מחליף את המדגם...'), findsOneWidget);
    for (final k in ['bench-p1', 'bench-p2', 'bench-p3', 'bench-newsample', 'bench-mark', 'bench-export']) { expect(t.widget<BrandButton>(find.byKey(ValueKey(k))).onTap, isNull, reason: k); }
    fb.replacing = false; fb.notifyListeners(); await t.pumpAndSettle(); expect(find.text('מחליף את המדגם...'), findsNothing);
    expect(t.widget<BrandButton>(find.byKey(const ValueKey('bench-p3'))).onTap, isNotNull); expect(t.widget<BrandButton>(find.byKey(const ValueKey('bench-p1'))).onTap, isNotNull);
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
    expect(find.textContaining('הרצה 3 מתוך 8'), findsOneWidget); expect(find.text('נותחו 57 מתוך 200'), findsOneWidget); expect(find.text('ממתינים להתקררות (0:00)'), findsOneWidget);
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

  testWidgets('the run buttons wait for the people load; a failed model lets it run and says so', (t) async {
    phoneView(t); final fb = FakeBench()..p1 = true..bestPx = 1536, pp = _People()..set(false, false);
    await t.pumpWidget(hostScreen(BenchScreen(bench: fb, people: pp.bp))); await t.pumpAndSettle();
    expect(find.text('ממתינים לטעינת זיהוי האנשים'), findsOneWidget);
    for (final k in ['bench-p1', 'bench-p2']) { expect(t.widget<BrandButton>(find.byKey(ValueKey(k))).onTap, isNull, reason: k); }
    pp.set(true, false); await t.pumpAndSettle();
    expect(find.text('ממתינים לטעינת זיהוי האנשים'), findsNothing); expect(find.text('זיהוי האנשים לא זמין: מדדי האנשים לא יימדדו'), findsOneWidget);
    for (final k in ['bench-p1', 'bench-p2']) { expect(t.widget<BrandButton>(find.byKey(ValueKey(k))).onTap, isNotNull, reason: k); }
    pp.set(true, true); await t.pumpAndSettle(); expect(find.text('זיהוי האנשים לא זמין: מדדי האנשים לא יימדדו'), findsNothing);
  });

  testWidgets('the entry opens while the people model loads, and the screen waits for it', (t) async {
    phoneView(t); final st = demo(Stage.years)..demoLive = false..demoLoading = true..bench = FakeBench();
    await t.pumpWidget(host(st, reduce: true)); await t.pump(const Duration(milliseconds: 500));
    await t.longPress(find.byKey(const ValueKey('bench-open'))); await t.pumpAndSettle();
    expect(find.text('ממתינים לטעינת זיהוי האנשים'), findsOneWidget); expect(t.widget<BrandButton>(find.byKey(const ValueKey('bench-p1'))).onTap, isNull);
    st..demoLoading = false..notifyListeners(); await t.pumpAndSettle();
    expect(find.text('ממתינים לטעינת זיהוי האנשים'), findsNothing); expect(t.widget<BrandButton>(find.byKey(const ValueKey('bench-p1'))).onTap, isNotNull);
  });

  testWidgets('stop: the button says it is stopping and is disabled until the run has ended', (t) async {
    phoneView(t); final fb = FakeBench()..running = true..runName = 'ref-a'..runPos = 1..runCnt = 8..done = 3..total = 200;
    await t.pumpWidget(hostScreen(BenchScreen(bench: fb))); await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('bench-stop'))); await t.pumpAndSettle();
    expect(find.text('עוצרים...'), findsOneWidget); expect(t.widget<BrandButton>(find.byKey(const ValueKey('bench-stop'))).onTap, isNull);
    fb..running = false..fakeStopping = false..msg = 'המדידה נעצרה'..notifyListeners(); await t.pumpAndSettle();
    expect(find.text('עוצרים...'), findsNothing); expect(find.text('המדידה נעצרה'), findsOneWidget);
  });

  testWidgets('during a run the screen does not check the run files on every photo', (t) async {
    phoneView(t); final fb = FakeBench()..fin = ['ref-a'];
    await t.pumpWidget(hostScreen(BenchScreen(bench: fb))); await t.pumpAndSettle();
    fb..running = true..runName = 's1536'..runPos = 1..runCnt = 7..total = 200..notifyListeners(); await t.pumpAndSettle();
    final r0 = fb.reads;
    for (var i = 1; i <= 20; i++) { fb..done = i..notifyListeners(); await t.pump(); }
    expect(fb.reads, r0, reason: 'photos of the same run');
    fb..runPos = 2..runName = 's1280'..fin = ['ref-a', 's1536']..notifyListeners(); await t.pumpAndSettle();
    expect(fb.reads, greaterThan(r0)); expect(find.textContaining('s1536 ·'), findsOneWidget); // a run completed: read again
    final r1 = fb.reads; fb..running = false..notifyListeners(); await t.pumpAndSettle(); expect(fb.reads, greaterThan(r1));
  });

  testWidgets('marking: a face whose crop cannot be loaded can only be answered not sure', (t) async {
    phoneView(t); noCrop.add('demo-s4');
    final fb = FakeBench()..disp = [(photo: 4, face: 0, box: [0.1, 0.1, 0.2, 0.2]), (photo: 9, face: 1, box: [0.5, 0.5, 0.6, 0.6])];
    await t.pumpWidget(hostScreen(MarkScreen(bench: fb, crop: fakeCrop, photo: fakePhoto))); await t.pumpAndSettle();
    expect(find.text('לא ניתן לטעון את התמונה'), findsOneWidget);
    expect(t.widget<BrandButton>(find.byKey(const ValueKey('mark-f'))).onTap, isNull); expect(t.widget<BrandButton>(find.byKey(const ValueKey('mark-n'))).onTap, isNull);
    expect(t.widget<BrandButton>(find.byKey(const ValueKey('mark-u'))).onTap, isNotNull); expect(t.widget<TextButton>(find.byKey(const ValueKey('mark-undo'))).onPressed, isNotNull);
    await t.tap(find.byKey(const ValueKey('mark-f'))); await t.pumpAndSettle(); expect(fb.calls, isEmpty);
    await t.tap(find.byKey(const ValueKey('mark-u'))); await t.pumpAndSettle(); expect(fb.calls.last, 'mark:4:0.1,0.1,0.2,0.2:u');
    expect(find.text('לא ניתן לטעון את התמונה'), findsNothing); expect(t.widget<BrandButton>(find.byKey(const ValueKey('mark-f'))).onTap, isNotNull);
  });

  testWidgets('marking: bytes that do not decode lead to the same state', (t) async {
    phoneView(t); final fb = FakeBench()..disp = [(photo: 4, face: 0, box: [0.1, 0.1, 0.2, 0.2])];
    Future<Uint8List?> bad(String id, List<double> b) async => Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
    await t.pumpWidget(hostScreen(MarkScreen(bench: fb, crop: bad, photo: fakePhoto))); await t.pumpAndSettle();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200))); await t.pumpAndSettle();
    expect(find.text('לא ניתן לטעון את התמונה'), findsOneWidget); expect(t.widget<BrandButton>(find.byKey(const ValueKey('mark-f'))).onTap, isNull);
  });

  testWidgets('marking: face and not a face stay disabled until the crop has loaded', (t) async {
    phoneView(t); final cs = <String, Completer<Uint8List?>>{};
    Future<Uint8List?> slow(String id, List<double> b) { cropCalls.add(id); return (cs[id] = Completer<Uint8List?>()).future; }
    final fb = FakeBench()..disp = [(photo: 4, face: 0, box: [0.1, 0.1, 0.2, 0.2]), (photo: 9, face: 1, box: [0.5, 0.5, 0.6, 0.6])];
    await t.pumpWidget(hostScreen(MarkScreen(bench: fb, crop: slow, photo: fakePhoto))); await t.pump();
    BrandButton btn(String k) => t.widget<BrandButton>(find.byKey(ValueKey(k)));
    expect(btn('mark-f').onTap, isNull); expect(btn('mark-n').onTap, isNull); expect(btn('mark-u').onTap, isNotNull);
    await t.tap(find.byKey(const ValueKey('mark-f'))); await t.pump(); expect(fb.calls, isEmpty);
    cs['demo-s4']!.complete(demoPng(3, w: 40, h: 40)); await t.pump(); await t.pump();
    expect(btn('mark-f').onTap, isNotNull); expect(btn('mark-n').onTap, isNotNull);
    await t.tap(find.byKey(const ValueKey('mark-f'))); await t.pump(); await t.pump();
    expect(fb.calls, ['mark:4:0.1,0.1,0.2,0.2:f']); expect(cropCalls.last, 'demo-s9');
    expect(btn('mark-f').onTap, isNull, reason: 'the next face is not loaded yet'); expect(btn('mark-n').onTap, isNull);
    await t.tap(find.byKey(const ValueKey('mark-n'))); await t.pump(); expect(fb.calls.length, 1, reason: 'a fast second tap marks nothing blind');
    cs['demo-s9']!.complete(demoPng(5, w: 40, h: 40)); await t.pumpAndSettle(); expect(btn('mark-n').onTap, isNotNull);
  });

  testWidgets('the cool-down line shows the time waited; runs of another sample are named', (t) async {
    phoneView(t); final fb = FakeBench()..running = true..runName = 's1280'..runPos = 3..runCnt = 8..total = 200..cooling = true..coolSec = 200;
    await t.pumpWidget(hostScreen(BenchScreen(bench: fb))); await t.pumpAndSettle();
    expect(find.text('ממתינים להתקררות (3:20)'), findsOneWidget);
    fb..coolSec = 65..notifyListeners(); await t.pump(); expect(find.text('ממתינים להתקררות (1:05)'), findsOneWidget);
    final f2 = FakeBench()..fakeForeign = ['s1536'];
    await t.pumpWidget(hostScreen(BenchScreen(key: const ValueKey('f2'), bench: f2))); await t.pumpAndSettle();
    expect(find.text(kBenchForeign), findsOneWidget);
    final f3 = FakeBench(); await t.pumpWidget(hostScreen(BenchScreen(key: const ValueKey('f3'), bench: f3))); await t.pumpAndSettle();
    expect(find.text(kBenchForeign), findsNothing);
  });

  testWidgets('marking: the counter counts the answers given before against the cap', (t) async {
    phoneView(t); final fb = FakeBench()..preAnswered = 10..disp = [for (var i = 0; i < 3; i++) (photo: i, face: 0, box: [0.1, 0.1, 0.2, 0.2])];
    await t.pumpWidget(hostScreen(MarkScreen(bench: fb, crop: fakeCrop, photo: fakePhoto))); await t.pumpAndSettle();
    expect(find.text('11 מתוך 13'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('mark-f'))); await t.pumpAndSettle(); expect(find.text('12 מתוך 13'), findsOneWidget);
  });

  test('while a benchmark runs: no re-list on resume, no continued job, no people rescan', () async {
    final st = _ScanProbe()..stage = Stage.years; await st.loadYears(); st.calls.clear();
    final fb = FakeBench()..running = true; st.useBench(fb);
    st.stage = Stage.results; await st.onResume(); expect(st.calls, isEmpty, reason: 'onResume');
    st.job = ScanJob(m: 'all', y: [2024], f: false, n: 3, d: 1, st: 'pause', t: 1); await st.continueJob(); expect(st.calls, isEmpty, reason: 'continueJob'); expect(st.job!.d, 1);
    st..job = null..faceStore = FaceStore('')..analyzed = []..chosenYears.add(2024); await st.confirmPeople({}); expect(st.calls, isEmpty, reason: 'confirmPeople');
    fb.running = false; await st.onResume(); expect(st.calls, contains('list'), reason: 'without a run onResume re-lists as before');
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
      MarkScreen(bench: FakeBench()..disp = [(photo: 7, face: 0, box: [0.1, 0.1, 0.2, 0.2])], crop: (id, b) async => null, photo: fakePhoto),
      BenchScreen(bench: FakeBench(), people: (_People()..set(false, true)).bp),
      BenchScreen(bench: FakeBench(), people: (_People()..set(true, false)).bp),
      BenchScreen(bench: FakeBench()..msg = kBenchLeft),
      BenchScreen(bench: FakeBench()..running = true..cooling = true..coolSec = 200..runName = 'ref-b'..runPos = 8..runCnt = 8..fakeForeign = ['s1536']),
      BenchScreen(bench: FakeBench()..running = true..fakeStopping = true..runName = 'ref-a'..runPos = 1..runCnt = 8),
    ];
    for (final s in screens) { await t.pumpWidget(hostScreen(s)); await t.pumpAndSettle(); check(); }
    // the back dialog during a run
    final fb = FakeBench()..running = true..runName = 'p2-2048'..runPos = 6..runCnt = 8;
    await t.pumpWidget(hostScreen(Builder(builder: (c) => Center(child: TextButton(onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => BenchScreen(bench: fb))), child: const Text('פתחו'))))));
    await t.tap(find.text('פתחו')); await t.pumpAndSettle(); await t.binding.handlePopRoute(); await t.pumpAndSettle();
    expect(find.text('לעצור את המדידה?'), findsOneWidget); check();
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
