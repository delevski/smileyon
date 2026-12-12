import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smileyon_app/analyzer.dart';
import 'package:smileyon_app/cache.dart';
import 'package:smileyon_app/main.dart';
import 'demo.dart';

// Demo data only: fictional photos from demoShot.

/// The real AppState with a fake gallery; the scan itself is only recorded (the loop is not under test here).
class ScanState extends AppState {
  ScanState() { ready = true; }
  final List<String> calls = []; List<Shot> gallery = [];
  @override Future<({bool access, bool full})> askGallery() async => (access: true, full: true);
  @override Future<List<Shot>> listGallery() async => gallery;
  @override Future<bool> scanAll() async { calls.add('scanAll'); return true; }
  Future<void> loadYearsFrom(List<Shot> g) { gallery = g; return loadYears(); }
}

/// A DemoState whose confirmation numbers are fixed.
class _Preview extends DemoState {
  _Preview(this.todo, this.skipped);
  final int todo, skipped;
  @override ({int todo, int skipped}) scanPreview(String mode) => (todo: todo, skipped: skipped);
}

/// 6 shots of 2024 and 3 of 2023; the ids in [cached] have an analysis record.
List<Shot> _gallery() => [for (int i = 0; i < 6; i++) demoShot(i, 2024), for (int i = 6; i < 9; i++) demoShot(i, 2023)];

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('loadYears on a first start runs no scan', () async {
    final st = ScanState()..stage = Stage.years; await st.loadYearsFrom(_gallery());
    expect(st.stage, Stage.years); expect(st.calls, isNot(contains('scanAll'))); expect(st.job, isNull); expect(st.all, hasLength(9));
  });

  test('scanPreview counts to-do and skipped, and changes nothing', () async {
    final g = _gallery(); final c = ScanCache(''); c.putShot('demo-0', g[0].toRec()); c.putShot('demo-1', g[1].toRec());
    final st = ScanState()..cache = c; await st.loadYearsFrom(g);
    st.chosenYears..clear()..add(2024);
    expect(st.scanPreview('all'), (todo: 7, skipped: 2)); // 9 photos, 2 analysed
    expect(st.scanPreview('years'), (todo: 4, skipped: 2)); // only the 6 of 2024: 4 left
    expect(st.job, isNull); expect(st.chosenYears, {2024}); expect(st.calls, isEmpty);
  });

  test('startScan("years") stores the planned ids, startScan("all") stores none and takes every year', () async {
    final st = ScanState(); await st.loadYearsFrom(_gallery()); st.chosenYears..clear()..add(2024);
    await st.startScan('years');
    var j = st.job!; expect(j.m, 'years'); expect(j.y, [2024]); expect(j.f, isFalse); expect(j.ids.length, j.n); expect(j.n, 6); expect(j.ids.every((id) => int.parse(id.split('-')[1]) < 6), isTrue);
    expect(st.calls, ['scanAll']);
    final a = ScanState(); await a.loadYearsFrom(_gallery()); a.chosenYears..clear()..add(2024);
    await a.startScan('all');
    j = a.job!; expect(j.m, 'all'); expect(j.ids, isEmpty); expect(j.n, 9); expect(j.y, [2023, 2024]);
    expect(a.chosenYears, a.yearCounts.keys.toSet()); expect(a.calls, ['scanAll']);
  });

  test('startScan is refused while a job exists', () async {
    final st = ScanState(); await st.loadYearsFrom(_gallery());
    st.job = ScanJob(m: 'all', y: [2024], f: false, n: 1, t: 1); await st.startScan('years');
    expect(st.calls, isEmpty); expect(st.job!.m, 'all');
  });

  test('startScan is refused while busy', () async {
    final st = ScanState(); await st.loadYearsFrom(_gallery()); st.busy = true;
    await st.startScan('all'); expect(st.calls, isEmpty); expect(st.job, isNull);
  });

  testWidgets('the years screen has two scan actions and each asks before it starts', (t) async {
    phoneView(t); final st = _Preview(7, 5)..stage = Stage.years; final d = demo(Stage.years); st..all = d.all..yearCounts = d.yearCounts..chosenYears.addAll(d.chosenYears);
    await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.text('סריקה אוטומטית של כל הגלריה'), findsNothing); expect(find.text('התחל ניתוח ידני'), findsNothing);
    expect(find.byKey(const ValueKey('scan-years')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('scan-all'))); await t.pumpAndSettle();
    expect(st.calls, isNot(contains('startScan:all')));
    expect(find.text('ינותחו 7 תמונות'), findsOneWidget); expect(find.text('5 תמונות כבר נותחו ולא ינותחו שוב'), findsOneWidget);
    expect(find.text('סריקה של כל הגלריה יכולה לקחת זמן רב. אפשר להשהות ולהמשיך בכל רגע.'), findsOneWidget);
    await t.tap(find.text('ביטול')); await t.pumpAndSettle(); expect(find.byKey(const ValueKey('scan-go')), findsNothing); expect(st.calls, isNot(contains('startScan:all')));
    await t.tap(find.byKey(const ValueKey('scan-all'))); await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('scan-go'))); await t.pumpAndSettle();
    expect(st.calls, contains('startScan:all'));
    await t.tap(find.byKey(const ValueKey('scan-years'))); await t.pumpAndSettle();
    expect(find.text('סריקת השנים שנבחרו'), findsNWidgets(2)); expect(find.text('סריקה של כל הגלריה יכולה לקחת זמן רב. אפשר להשהות ולהמשיך בכל רגע.'), findsNothing);
    await t.tap(find.byKey(const ValueKey('scan-go'))); await t.pumpAndSettle();
    expect(st.calls, contains('startScan:years'));
  });

  testWidgets('nothing to analyse: the sheet says so', (t) async {
    phoneView(t); final st = _Preview(0, 12)..stage = Stage.years; final d = demo(Stage.years); st..all = d.all..yearCounts = d.yearCounts..chosenYears.addAll(d.chosenYears);
    await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('scan-all'))); await t.pumpAndSettle();
    expect(find.text('כל התמונות כבר נותחו. הבחירה תיעשה מהן.'), findsOneWidget); expect(find.textContaining('ינותחו 0'), findsNothing);
  });

  testWidgets('both scan buttons are disabled while a job exists', (t) async {
    phoneView(t); final st = demo(Stage.years)..job = ScanJob(m: 'all', y: [2024], f: false, n: 1, t: 1);
    await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('scan-all')), warnIfMissed: false); await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('scan-years')), warnIfMissed: false); await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('scan-go')), findsNothing);
  });
}
