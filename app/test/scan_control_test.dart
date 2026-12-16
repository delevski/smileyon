import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smileyon_app/analyzer.dart';
import 'package:smileyon_app/cache.dart';
import 'package:smileyon_app/main.dart';
import 'demo.dart';

// Demo data only: fictional photos from demoShot.

/// The real AppState with a fake gallery and a scripted analysis: the real scan loop runs; each photo's analysis waits until the test calls [finish] (true) or [fail] (false).
/// Cache and job file live in a temp directory of their own. The ranking step is only counted, the screen lock only recorded, the clock is [clock].
class ScanState extends AppState {
  ScanState([String? d]) : dir = d ?? _tmp() { ready = true; cache = ScanCache('$dir/scan_cache.json'); jobFile = ScanJobFile('$dir/scan_job.json'); }
  final String dir;
  final List<String> calls = []; List<Shot> gallery = []; bool access = true; Completer<void>? listGate;
  final Map<int, Completer<bool>> _pend = {}; final List<int> analysed = []; final List<bool> awake = [];
  int maxInFlight = 0, rankCalls = 0, newScanCalls = 0, resetCalls = 0, clock = 1000000;
  /// Photos in flight, in the order they were started; [inFlight] is the last one started. [slots]: the slot of every call; [slotClash]: a slot was used by two analyses at once.
  final List<int> open = []; final List<int> slots = []; final Set<int> _busy = {}; bool slotClash = false;
  int? get inFlight => open.isEmpty ? null : open.last;
  @override Future<void> keepAwake(bool on) async => awake.add(on);
  @override int nowMs() => clock;
  @override void newScan() { newScanCalls++; super.newScan(); }
  @override void resetTimeouts() { resetCalls++; super.resetTimeouts(); }
  @override Future<void> rankStep() async { rankCalls++; stage = Stage.results; }
  @override Future<bool> analyzeShot(Shot s, {int slot = 0}) async {
    final i = int.parse(s.a.id.split('-')[1]); calls.add('analyze:$i'); slots.add(slot); if (!_busy.add(slot)) slotClash = true; open.add(i); if (open.length > maxInFlight) maxInFlight = open.length;
    final c = _pend.putIfAbsent(i, () => Completer<bool>());
    try { final ok = await c.future; if (ok) analysed.add(i); return ok; } finally { if (identical(_pend[i], c)) _pend.remove(i); open.remove(i); _busy.remove(slot); }
  }
  @override Future<({bool access, bool full})> askGallery() async => (access: access, full: access);
  @override Future<List<Shot>> listGallery() async { final g = listGate; if (g != null) await g.future; return access ? gallery : <Shot>[]; }
  @override Future<String> docsDir() async => dir;
  Completer<void>? peopleGate; String? storeBoom; // peopleGate: the people load waits on it; storeBoom: storing this photo id throws once
  @override Future<void> loadPeople() async { final g = peopleGate; if (g != null) await g.future; }
  @override void storeShot(Shot s) { if (s.a.id == storeBoom) { storeBoom = null; throw StateError('demo store'); } super.storeShot(s); }
  void _done(int i, bool v) { var c = _pend[i]; if (c == null || c.isCompleted) { c = Completer<bool>(); _pend[i] = c; } c.complete(v); }
  void finish(int i) => _done(i, true);
  void fail(int i) => _done(i, false);
  /// Photo [i]'s analysis throws.
  void boom(int i) { var c = _pend[i]; if (c == null || c.isCompleted) { c = Completer<bool>(); _pend[i] = c; } c.completeError(StateError('demo analysis')); }
  Set<String> get failedNow => failedIds;
  Future<void> loadYearsFrom(List<Shot> g) { gallery = g; return loadYears(); }
}

final List<Directory> _dirs = [];
String _tmp() { final d = Directory.systemTemp.createTempSync('smy_scan_'); _dirs.add(d); return d.path; }
/// Lets the loop run until it waits again (file writes are real).
Future<void> tick() => Future<void>.delayed(const Duration(milliseconds: 40));
/// Polls [read] until it gives a value that [ok] accepts; fails after [max]. For state that real file writes (and the cache's isolate) reach in their own time.
Future<T> until<T>(Future<T?> Function() read, bool Function(T) ok, {Duration max = const Duration(seconds: 5)}) async {
  final end = DateTime.now().add(max);
  while (true) { final v = await read(); if (v != null && ok(v)) return v; if (DateTime.now().isAfter(end)) { fail('state not reached within $max (last: $v)'); } await Future<void>.delayed(const Duration(milliseconds: 5)); }
}
/// The job file after every write queued so far (cache first: a pause saves the cache, then the job).
Future<ScanJob?> disk(ScanState st) async { await st.cache!.pending; await st.jobFile!.pending; return st.jobFile!.load(); }
/// The cache file's record count after every cache write queued so far.
Future<int> cacheOnDisk(ScanState st) async { await st.cache!.pending; final c = ScanCache('${st.dir}/scan_cache.json'); await c.load(); return c.shotCount; }
/// Waits until photo [i] is in flight.
Future<void> flying(ScanState st, int i) => until<bool>(() async => st.open.contains(i), (v) => v);
/// Finishes every photo in flight until [run] completes.
Future<void> drain(ScanState st, Future<void> run) async { var end = false; unawaited(run.whenComplete(() => end = true)); while (!end) { await tick(); for (final i in [...st.open]) { st.finish(i); } } }
/// 6 demo shots of 2024 (all created at the same time, so 'all' keeps this order).
List<Shot> _six() => [for (int i = 0; i < 6; i++) demoShot(i, 2024)];
Future<ScanState> _st({List<Shot>? g}) async { final st = ScanState()..stage = Stage.years; await st.loadYearsFrom(g ?? _six()); return st; }
/// A cache whose save throws once [boom] is set.
class _Boom extends ScanCache { _Boom(super.path); bool boom = false; @override Future<void> save() async { if (boom) throw const FileSystemException('demo'); return super.save(); } }

/// A cache whose save starts the real write at once (its copy of the records is taken as in the product) but completes only when [gate] is released.
class _Slow extends ScanCache { _Slow(super.path); Completer<void>? gate; @override Future<void> save() async { final f = super.save(), g = gate; if (g != null) await g.future; await f; } }

/// A DemoState whose confirmation numbers are fixed.
class _Preview extends DemoState {
  _Preview(this.todo, this.skipped);
  final int todo, skipped;
  @override ({int todo, int skipped}) scanPreview(String mode) => (todo: todo, skipped: skipped);
}

/// 6 shots of 2024 and 3 of 2023; the ids in [cached] have an analysis record.
List<Shot> _gallery() => [for (int i = 0; i < 6; i++) demoShot(i, 2024), for (int i = 6; i < 9; i++) demoShot(i, 2023)];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDownAll(() { for (final d in _dirs) { try { d.deleteSync(recursive: true); } catch (_) {} } });

  test('loadYears on a first start runs no scan', () async {
    final st = ScanState()..stage = Stage.years; await st.loadYearsFrom(_gallery());
    expect(st.stage, Stage.years); expect(st.calls, isEmpty, reason: 'no photo analysed'); expect(st.job, isNull); expect(await disk(st), isNull); expect(st.all, hasLength(9));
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
    var run = st.startScan('years'); await tick(); // the loop runs: the first photo is in flight
    var j = st.job!; expect(j.m, 'years'); expect(j.y, [2024]); expect(j.f, isFalse); expect(j.ids.length, j.n); expect(j.n, 6); expect(j.ids.every((id) => int.parse(id.split('-')[1]) < 6), isTrue);
    expect(st.inFlight, isNotNull); expect((await disk(st))!.ids, j.ids);
    await drain(st, run); expect(st.analysed, hasLength(6));
    final a = ScanState(); await a.loadYearsFrom(_gallery()); a.chosenYears..clear()..add(2024);
    run = a.startScan('all'); await tick();
    j = a.job!; expect(j.m, 'all'); expect(j.ids, isEmpty); expect(j.n, 9); expect(j.y, [2023, 2024]);
    expect(a.chosenYears, a.yearCounts.keys.toSet()); expect(a.inFlight, isNotNull);
    await drain(a, run); expect(a.analysed, hasLength(9));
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

  // Task 5: the real loop with a scripted analysis.
  test('pause takes effect after the photo in work, saves, releases the screen; resume continues without repeating a photo', () async {
    final st = await _st();
    final run = st.startScan('all'); await flying(st, 0); st.finish(0); await flying(st, 1); // photo 0 done
    st.pauseScan(); st.finish(1); await tick(); expect(st.awake.last, isTrue, reason: 'photo 2 is still in work'); expect(st.open, [2]); st.finish(2); // photos 1 and 2 were in work
    await until<bool>(() async => st.awake.last, (v) => !v); expect(st.paused, isTrue); expect(st.analysed, [0, 1, 2]); final jp = (await disk(st))!; expect(jp.st, 'pause'); expect(jp.d, 3); // the screen is released after the pause saves were awaited
    expect(st.awake.last, isFalse); expect(st.eta, ''); expect(st.inFlight, isNull, reason: 'nothing is analysed while paused'); expect(st.calls, hasLength(3));
    expect(st.scanDone, 3); expect(st.scanLeft, 3); expect(st.jobLeftover, isFalse, reason: 'a paused loop is alive, not a leftover');
    st.resumeScan(); for (var i = 3; i < 6; i++) { await tick(); st.finish(i); } await run;
    expect(st.analysed, [0, 1, 2, 3, 4, 5]); expect(st.job, isNull); expect(await disk(st), isNull);
    expect(st.paused, isFalse); expect(st.rankCalls, 1); expect(st.stage, Stage.results);
  });

  test('cancel keeps what was analysed, deletes the job, does not rank', () async {
    final st = await _st();
    final run = st.startScan('all'); await tick(); st.finish(0); await tick(); st.cancelScan(); st.finish(1); st.finish(2); await run; // 1 and 2 were in work: kept
    expect(st.rankCalls, 0); expect(st.stage, Stage.years); expect(st.cache!.shotIds.length, 3); expect(st.job, isNull); expect(st.calls, hasLength(3));
    expect(await disk(st), isNull); expect(st.msg, ''); expect(st.paused, isFalse); expect(st.analysed, [0, 1, 2]);
    expect(await cacheOnDisk(st), 3, reason: 'saved, as at a normal end');
  });

  test('cancel from the results goes back to the picks', () async {
    final st = await _st(); final d = demo(Stage.results); st.results.addAll(d.results);
    final run = st.startScan('all'); await tick(); st.pauseScan(); st.finish(0); st.finish(1); await tick(); await st.cancelScan(); await run;
    expect(st.stage, Stage.results); expect(st.rankCalls, 0); expect(st.job, isNull); expect(st.results.keys, [2024, 2023]);
  });

  test('a photo in flight across a background period is not stored and is analysed again', () async {
    final st = await _st();
    final run = st.startScan('all'); await tick();
    st.onLifecycle(AppLifecycleState.paused); st.fail(0); st.fail(1); await tick(); // both results arrive while held
    expect(st.cache!.shotIds, isEmpty); expect(st.failedNow, isEmpty); expect(st.job!.d, 0);
    expect(st.held, isTrue); expect(st.inFlight, isNull); expect(st.awake.last, isFalse); await until<bool>(() async => st.awake.last, (v) => !v); expect((await disk(st))!.st, 'run', reason: 'held, not paused by the customer'); expect((await disk(st))!.d, 0);
    st.onLifecycle(AppLifecycleState.inactive); await tick(); expect(st.inFlight, isNull, reason: 'inactive does not release a hold');
    st.onLifecycle(AppLifecycleState.resumed); await tick(); st.finish(0); await drain(st, run);
    expect(st.analysed.first, 0); expect(st.analysed.where((i) => i == 0).length, 1); expect(st.analysed, [0, 1, 2, 3, 4, 5]); expect(st.failedNow, isEmpty);
  });

  test('inactive alone does not hold the scan', () async {
    final st = await _st();
    final run = st.startScan('all'); await tick(); st.onLifecycle(AppLifecycleState.inactive); st.finish(0); await tick();
    expect(st.held, isFalse); expect(st.analysed, [0]); expect(st.open, [1, 2]);
    await drain(st, run);
  });

  test('a hold does not release a pause the customer asked for', () async {
    final st = await _st();
    final run = st.startScan('all'); await tick(); st.finish(0); await tick();
    st.pauseScan(); st.finish(1); st.finish(2); await tick();
    st.onLifecycle(AppLifecycleState.paused); st.onLifecycle(AppLifecycleState.resumed); await tick();
    expect(st.paused, isTrue); expect(st.inFlight, isNull);
    st.onLifecycle(AppLifecycleState.hidden); st.resumeScan(); await tick(); expect(st.held, isTrue); expect(st.inFlight, isNull, reason: 'resume does not release a hold');
    st.onLifecycle(AppLifecycleState.resumed); await tick(); expect(st.open, [3, 4]);
    await drain(st, run); expect(st.analysed, [0, 1, 2, 3, 4, 5]);
  });

  test('cache and job are saved when 20 seconds passed, not per 50 photos', () async {
    final st = await _st();
    final run = st.startScan('all'); await flying(st, 0); st.finish(0); await flying(st, 2); st.finish(1); await flying(st, 3); // the loop has passed photo 1: any save of it is queued by now
    expect((await disk(st))!.d, 0, reason: 'no save per photo'); expect(await cacheOnDisk(st), 0);
    st.clock += 20000; st.finish(2); await flying(st, 4); // photo 4 starts after the save
    expect((await disk(st))!.d, 3); expect(await cacheOnDisk(st), 3);
    st.clock += 19999; st.finish(3); await flying(st, 5); expect((await disk(st))!.d, 3, reason: 'not yet 20 s since the last save');
    await drain(st, run);
  });

  test('a job left by a killed process is offered, not started; continueJob analyses only what is left', () async {
    final dir = _tmp(), g = _six(), c = ScanCache('$dir/scan_cache.json');
    for (int i = 0; i < 3; i++) { c.putShot('demo-$i', g[i].toRec()); } await c.save();
    await ScanJobFile('$dir/scan_job.json').save(ScanJob(m: 'all', y: [2024], f: false, n: 6, d: 3, t: 1)); // st: run, as a killed process leaves it
    SharedPreferences.setMockInitialValues({'welcomed': true});
    final st2 = ScanState(dir)..gallery = g; await st2.init();
    expect(st2.jobLeftover, isTrue); expect(st2.inFlight, isNull); expect(st2.stage, isNot(Stage.scanning)); expect(st2.job!.st, 'pause'); expect(st2.calls, isEmpty);
    expect(st2.scanDone, 3); expect(st2.scanLeft, 3);
    final run = st2.continueJob(); await tick(); expect(st2.jobLeftover, isFalse); await drain(st2, run);
    expect(st2.analysed, [3, 4, 5]); expect(st2.job, isNull); expect(await disk(st2), isNull); expect(st2.rankCalls, 1);
  });

  test('continueJob with an empty gallery listing keeps the job', () async {
    final st = await _st(); final j = ScanJob(m: 'all', y: [2024], f: false, n: 6, d: 2, st: 'pause', t: 1); st.job = j; await st.jobFile!.save(j);
    st.gallery = []; await st.continueJob();
    expect(st.job, isNotNull); expect(st.msg, 'אין גישה לתמונות כרגע. הסריקה שלא הסתיימה נשמרה.'); expect((await disk(st))!.d, 2); expect(st.calls, isEmpty); expect(st.busy, isFalse);
    st..gallery = _six()..access = false; await st.continueJob(); expect(st.job, same(j)); expect(st.msg, 'אין גישה לתמונות כרגע. הסריקה שלא הסתיימה נשמרה.');
  });

  test('double taps: pause then cancel, resume twice, start during a leftover job', () async {
    final st = await _st();
    var run = st.startScan('all'); unawaited(st.startScan('all')); await tick();
    st.pauseScan(); st.pauseScan(); st.finish(0); await tick(); st.resumeScan(); st.resumeScan(); await tick(); expect(st.inFlight, 1); st.finish(1); await tick();
    st.pauseScan(); st.finish(2); st.finish(3); await tick(); await st.cancelScan(); await st.cancelScan(); await run;
    expect(st.maxInFlight, 2, reason: 'one loop: the second start was refused'); expect(st.stage, isNot(Stage.scanning)); expect(st.job, isNull); expect(st.analysed, [0, 1, 2, 3]); expect(st.calls.where((c) => c == 'analyze:0').length, 1);
    st.pauseScan(); st.resumeScan(); expect(st.paused, isFalse, reason: 'no loop: nothing');
    final j = ScanJob(m: 'all', y: [2024], f: false, n: 6, d: 3, st: 'pause', t: 1); st.job = j; await st.jobFile!.save(j); // a leftover job
    await st.startScan('years'); expect(st.job, same(j)); expect(st.calls.length, 4, reason: 'nothing started');
    run = st.continueJob(); unawaited(st.continueJob()); await drain(st, run);
    expect(st.maxInFlight, 2); expect(st.slotClash, isFalse); expect(st.analysed, [0, 1, 2, 3, 4, 5]); expect(st.stage, isNot(Stage.scanning)); expect(st.job, isNull);
  });

  test('an empty to-do goes straight to ranking and leaves no job', () async {
    final g = _six(), st = ScanState(); for (final s in g) { st.cache!.putShot(s.a.id, s.toRec()); } st.stage = Stage.years; await st.loadYearsFrom(g);
    await st.startScan('all');
    expect(st.rankCalls, 1); expect(await disk(st), isNull); expect(st.job, isNull); expect(st.calls, isEmpty);
  });

  test('reset is refused during a pause and deletes a leftover job', () async {
    final st = await _st();
    final run = st.startScan('all'); await tick(); st.pauseScan(); st.finish(0); st.finish(1); await tick();
    await st.resetCache(); expect(st.cache!.shotIds.length, 2, reason: 'refused: nothing deleted'); expect(st.job, isNotNull); expect(st.paused, isTrue);
    await st.cancelScan(); await run;
    final j = ScanJob(m: 'all', y: [2024], f: false, n: 6, d: 1, st: 'pause', t: 1); st.job = j; await st.jobFile!.save(j);
    await st.resetCache(); expect(st.job, isNull); expect(await disk(st), isNull); expect(st.cache!.shotIds, isEmpty); expect(st.jobLeftover, isFalse);
  });

  test('a resumed job uses its own filter flag, not the toggle of the moment', () async {
    for (final f in [true, false]) {
      final st = await _st(); st..faceStore = demoPeople()..peopleReady = true; st.people.on = !f; // the toggle now is the opposite of the job's
      final j = ScanJob(m: 'all', y: [2024], f: f, n: 6, t: 1, st: 'pause'); st.job = j; await st.jobFile!.save(j);
      await drain(st, st.continueJob());
      if (f) { expect(st.stage, Stage.faces, reason: 'filtered job, nobody chosen: the people screen'); expect(st.rankCalls, 0); }
      else { expect(st.stage, Stage.results); expect(st.rankCalls, 1); }
    }
  });

  test('the screen lock is released on every exit: end, pause, cancel, throw', () async {
    final a = await _st(); await drain(a, a.startScan('all')); expect(a.awake.first, isTrue); expect(a.awake.last, isFalse); // end
    final b = await _st(); final rb = b.startScan('all'); await tick(); b.pauseScan(); b.finish(0); b.finish(1); await tick(); expect(b.awake, [true, false]); // pause
    b.resumeScan(); await tick(); expect(b.awake.last, isTrue); await b.cancelScan(); b.finish(2); b.finish(3); await rb; expect(b.awake.last, isFalse); // cancel
    final pc = ScanState(); final bc = _Boom('${pc.dir}/scan_cache.json'); pc..cache = bc..stage = Stage.years; await pc.loadYearsFrom(_six()); // throw: a checkpoint save fails
    final rc = pc.startScan('all'); await tick(); bc.boom = true; pc.clock += 20000; pc.finish(0); await tick(); expect(pc.stage, Stage.scanning, reason: 'photo 1 is still in work: awaited before the scan ends'); pc.finish(1); await rc;
    expect(pc.awake.last, isFalse); expect(pc.msg, 'הסריקה נכשלה, נסו שוב'); expect(pc.stage, Stage.years); expect(pc.paused, isFalse);
    expect(pc.job, isNotNull, reason: 'kept, so the card offers to continue'); expect((await disk(pc))!.st, 'pause'); expect(pc.jobLeftover, isTrue); expect(pc.rankCalls, 0);
  });

  test('a 30 s detection timeout streak of an earlier run does not skip a resumed run', () async {
    final st = await _st();
    final run = st.startScan('all'); await flying(st, 0); st.pauseScan(); st.finish(0); st.finish(1); await until<bool>(() async => st.awake.last, (v) => !v); st.resumeScan(); // a pause wait
    await flying(st, 2); st.onLifecycle(AppLifecycleState.paused); st.finish(2); st.finish(3); await tick(); st.onLifecycle(AppLifecycleState.resumed); // photos 2 and 3 spanned a hold: discarded, then a hold wait
    await drain(st, run);
    expect(st.newScanCalls, 1, reason: 'once at the start of the run: the run\'s timing goes on');
    expect(st.resetCalls, 4, reason: 'after the pause wait, for the discarded photos 2 and 3, after the hold wait'); expect(st.calls.where((c) => c == 'analyze:2').length, 2, reason: 'photo 2 again after its discarded result'); expect(st.calls.where((c) => c == 'analyze:3').length, 2); expect(st.cache!.shotIds.length, 6);
  });

  test('a hold that begins and ends while a photo is in flight: its result is thrown away, the timeout streak is reset, the photo is analysed again', () async {
    final st = await _st();
    final run = st.startScan('all'); await flying(st, 0);
    st.onLifecycle(AppLifecycleState.paused); st.onLifecycle(AppLifecycleState.resumed); // back before the result: no wait happens
    st.fail(0); await until<int>(() async => st.calls.length, (n) => n == 3); // the result (a failure, as a timeout gives) arrives; photo 0 is asked again
    expect(st.resetCalls, 1, reason: 'the discarded result must not count towards the skip streak'); expect(st.newScanCalls, 1);
    expect(st.cache!.shotIds, isEmpty); expect(st.failedNow, isEmpty); expect(st.job!.d, 0); expect(st.calls, ['analyze:0', 'analyze:1', 'analyze:0']); expect(st.open, [1, 0]);
    st.fail(1); await until<int>(() async => st.calls.length, (n) => n == 4); expect(st.resetCalls, 2, reason: 'photo 1 was in flight across the hold too'); expect(st.calls.last, 'analyze:1'); expect(st.failedNow, isEmpty); expect(st.job!.d, 0);
    st.finish(0); await drain(st, run);
    expect(st.analysed.first, 0); expect(st.analysed.where((i) => i == 0).length, 1); expect(st.failedNow, isEmpty); expect(st.cache!.shotIds, hasLength(6));
  });

  test('a refused startScan leaves no job and keeps the chosen years', () async {
    final st = await _st(g: _gallery()); st.chosenYears..clear()..add(2024);
    final t = st.scanAll(); await tick(); expect(st.inFlight, isNotNull); // a scan without a job holds the guard
    await st.startScan('all'); expect(st.chosenYears, {2024}); expect(st.job, isNull); expect(await disk(st), isNull);
    await drain(st, t);
    final b = await _st(g: _gallery()); b.chosenYears..clear()..add(2024); b.listGate = Completer();
    final rb = b.startScan('all'); await tick(); expect(b.busy, isTrue); await b.startScan('all'); b.listGate!.complete(); await tick(); await drain(b, rb);
    expect(b.maxInFlight, 2); expect(b.analysed, hasLength(9), reason: 'the second tap was refused, the first scan ran once'); expect(b.calls, hasLength(9));
  });

  test('a scan not started by startScan or continueJob leaves a leftover job and its file untouched', () async {
    final st = await _st(); st..faceStore = demoPeople()..peopleReady = true..stage = Stage.faces; st.chosenYears..clear()..add(2024);
    final j = ScanJob(m: 'all', y: [2024], f: true, n: 6, d: 1, st: 'pause', t: 1); st.job = j; await st.jobFile!.save(j);
    await drain(st, st.confirmPeople({st.people.shown().first.id})); // no analysed photo of 2024 yet: the scan runs first
    expect(st.analysed, hasLength(6)); expect(st.rankCalls, 1);
    expect(st.job, same(j)); expect(j.d, 1); expect(j.n, 6); final f = (await disk(st))!; expect(f.d, 1); expect(f.st, 'pause'); expect(st.jobLeftover, isTrue);
    // the same with a cancel and a pause in it
    final b = await _st(); b..faceStore = demoPeople()..peopleReady = true..stage = Stage.faces; b.chosenYears..clear()..add(2024);
    final jb = ScanJob(m: 'all', y: [2024], f: false, n: 6, d: 1, st: 'pause', t: 1); b.job = jb; await b.jobFile!.save(jb);
    final rb = b.confirmPeople({b.people.shown().first.id}); await tick(); b.pauseScan(); b.finish(0); b.finish(1); await tick(); await b.cancelScan(); await rb;
    expect(b.job, same(jb)); expect((await disk(b))!.d, 1); expect(b.stage, isNot(Stage.scanning));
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

  // Task 6: the scan screen and the card for an unfinished scan.
  DemoState scanning({bool paused = false}) { final st = demo(Stage.scanning)..job = ScanJob(m: 'all', y: [2024], f: false, n: 5200, d: 1768, t: 1)..eta = paused ? '' : 'נשארו בערך 48 דקות'..paused = paused..msg = ''; return st; }

  testWidgets('scanning: percent, counts, time left, pause and cancel', (t) async {
    phoneView(t); final st = scanning(); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.text('34%'), findsOneWidget); expect(find.byKey(const ValueKey('scan-pct')), findsOneWidget);
    expect(find.text('סורקים את הגלריה'), findsOneWidget); expect(find.text('נותחו 1,768 מתוך 5,200 תמונות'), findsOneWidget);
    expect(find.text('נשארו בערך 48 דקות'), findsOneWidget); expect(find.byKey(const ValueKey('scan-eta')), findsOneWidget); expect(find.text('המסך נשאר דולק בזמן הסריקה'), findsOneWidget);
    expect(find.byKey(const ValueKey('scan-resume')), findsNothing);
    await t.tap(find.byKey(const ValueKey('scan-pause'))); expect(st.calls, contains('pauseScan'));
  });

  testWidgets('paused: title, resume, no time left, no screen-on line', (t) async {
    phoneView(t); final st = scanning(paused: true); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.text('הסריקה מושהית'), findsOneWidget); expect(find.text('סורקים את הגלריה'), findsNothing);
    expect(find.byKey(const ValueKey('scan-eta')), findsNothing); expect(find.text('המסך נשאר דולק בזמן הסריקה'), findsNothing);
    expect(find.byKey(const ValueKey('scan-pause')), findsNothing); expect(find.text('34%'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('scan-resume'))); expect(st.calls, contains('resumeScan'));
  });

  testWidgets('cancel asks first', (t) async {
    phoneView(t); final st = scanning(); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('scan-cancel'))); await t.pumpAndSettle();
    expect(find.text('לבטל את הסריקה? התמונות שכבר נותחו נשמרות.'), findsOneWidget); expect(st.calls, isNot(contains('cancelScan')));
    await t.tap(find.text('המשיכו לסרוק')); await t.pumpAndSettle(); expect(st.calls, isNot(contains('cancelScan'))); expect(find.text('ביטול הסריקה'), findsNothing);
    await t.tap(find.byKey(const ValueKey('scan-cancel'))); await t.pumpAndSettle();
    await t.tap(find.text('ביטול הסריקה')); await t.pumpAndSettle(); expect(st.calls, contains('cancelScan'));
  });

  testWidgets('scanning without a job and without a live loop: no crash, no pause or cancel', (t) async {
    phoneView(t); final st = demo(Stage.scanning)..msg = 'מקבצים את הפנים'..demoLive = false; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.text('42%'), findsOneWidget); expect(find.byKey(const ValueKey('scan-pause')), findsNothing); expect(find.byKey(const ValueKey('scan-cancel')), findsNothing);
  });

  testWidgets('after the last photo: the grouping message, full bar, no buttons, no time left', (t) async {
    phoneView(t); final st = scanning()..job = ScanJob(m: 'all', y: [2024], f: false, n: 5200, d: 5200, t: 1)..demoLive = false..msg = 'מקבץ את האנשים שזוהו...'; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.text('מקבץ את האנשים שזוהו...'), findsOneWidget); expect(find.text('100%'), findsOneWidget);
    expect(find.byKey(const ValueKey('scan-pause')), findsNothing); expect(find.byKey(const ValueKey('scan-cancel')), findsNothing); expect(find.byKey(const ValueKey('scan-eta')), findsNothing);
    expect(find.text('נותחו 5,200 מתוך 5,200 תמונות'), findsNothing); expect(find.text('סורקים את הגלריה'), findsNothing); expect(find.text('המסך נשאר דולק בזמן הסריקה'), findsNothing);
  });

  testWidgets('a leftover job shows the card and disables the scan actions', (t) async {
    phoneView(t); final st = demo(Stage.years)..job = ScanJob(m: 'all', y: [2024], f: false, n: 5200, d: 1768, st: 'pause', t: 1);
    await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('job-card')), findsOneWidget); expect(find.text('סריקה שלא הסתיימה'), findsOneWidget); expect(find.text('נותחו 1,768 מתוך 5,200 תמונות'), findsOneWidget);
    expect(find.text('יש סריקה שלא הסתיימה. המשיכו או בטלו אותה כדי להתחיל סריקה אחרת.'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('scan-all')), warnIfMissed: false); await t.pumpAndSettle(); expect(find.byKey(const ValueKey('scan-go')), findsNothing);
    await t.tap(find.byKey(const ValueKey('job-drop'))); await t.pumpAndSettle(); expect(find.text('לבטל את הסריקה? התמונות שכבר נותחו נשמרות.'), findsOneWidget); expect(st.calls, isNot(contains('cancelScan')));
    await t.tap(find.text('ביטול הסריקה')); await t.pumpAndSettle(); expect(st.calls, contains('cancelScan'));
    await t.tap(find.byKey(const ValueKey('job-resume'))); expect(st.calls, contains('continueJob'));
  });

  testWidgets('no card and no explanation without a leftover job', (t) async {
    phoneView(t); final st = demo(Stage.years); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('job-card')), findsNothing); expect(find.textContaining('יש סריקה שלא הסתיימה'), findsNothing);
  });

  testWidgets('no Latin letters on the scan screen and the leftover card', (t) async {
    phoneView(t); final latin = RegExp(r'[A-Za-z]'); const brands = ['ML Kit', 'Gemini', 'smiley', 'ON']; final ver = RegExp(r'v\d+\.\d+\.\d+ \(\d+\)'); // names the app's own English-strings test allows (step list, logo)
    for (final st in [scanning(), scanning(paused: true), demo(Stage.years)..job = ScanJob(m: 'all', y: [2024], f: false, n: 5200, d: 1768, st: 'pause', t: 1)]) {
      await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
      for (final w in t.widgetList<Text>(find.byType(Text))) { var x = w.data ?? w.textSpan?.toPlainText() ?? ''; x = x.replaceAll(ver, ''); for (final b in brands) { x = x.replaceAll(b, ''); } expect(latin.hasMatch(x), isFalse, reason: x); }
    }
  });

  test('a photo whose storing throws counts as failed: the scan goes on, and a continued job does not start with it again', () async {
    final st = await _st(); st.storeBoom = 'demo-0';
    await drain(st, st.startScan('all'));
    expect(st.msg, isNot('הסריקה נכשלה, נסו שוב')); expect(st.rankCalls, 1); expect(st.job, isNull); expect(st.failedNow, {'demo-0'}); expect(st.cache!.shotIds, isNot(contains('demo-0'))); expect(st.calls.where((c) => c == 'analyze:0').length, 1);
    // the same failure, then a checkpoint save throws: the job is kept, and continuing it does not ask for photo 0 first
    final b = ScanState(); final bc = _Boom('${b.dir}/scan_cache.json'); b..cache = bc..stage = Stage.years..storeBoom = 'demo-0'; await b.loadYearsFrom(_six());
    final rb = b.startScan('all'); await flying(b, 0); b.finish(0); await flying(b, 2); bc.boom = true; b.clock += 20000; b.finish(1); await tick(); b.finish(2); await rb; // photo 2 was in work when the save threw: awaited
    expect(b.msg, 'הסריקה נכשלה, נסו שוב'); expect(b.jobLeftover, isTrue); expect(b.failedNow, contains('demo-0'));
    bc.boom = false; final n = b.calls.length; await drain(b, b.continueJob());
    expect(b.calls.skip(n).first, isNot('analyze:0')); expect(b.calls.skip(n), isNot(contains('analyze:0')), reason: 'failed this session: not planned again'); expect(b.job, isNull);
  });

  test('while the people model is prepared at the start of a scan, the state says so', () async {
    final st = ScanState()..peopleGate = Completer<void>(); await st.prepare(); st.stage = Stage.years; await st.loadYearsFrom(_six());
    final run = st.startScan('all'); await tick();
    expect(st.stage, Stage.scanning); expect(st.prepPeople, isTrue); expect(st.msg, 'מכין זיהוי אנשים...'); expect(st.inFlight, isNull);
    st.peopleGate!.complete(); await flying(st, 0); expect(st.prepPeople, isFalse);
    await drain(st, run);
  });

  testWidgets('scan screen: while people recognition is prepared, its line shows instead of the count', (t) async {
    phoneView(t); final st = scanning()..job = ScanJob(m: 'all', y: [2024], f: false, n: 904, d: 0, t: 1)..eta = ''..prepPeople = true..msg = 'מכין זיהוי אנשים...';
    await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.text('מכין זיהוי אנשים...'), findsOneWidget); expect(find.text('נותחו 0 מתוך 904 תמונות'), findsNothing);
    st..prepPeople = false..msg = ''..notifyListeners(); await t.pumpAndSettle(); expect(find.text('נותחו 0 מתוך 904 תמונות'), findsOneWidget);
  });

  testWidgets('picks with a leftover job: no update or scan-more buttons, the note and the card, continue works', (t) async {
    phoneView(t); final st = demo(Stage.results)..newCount = 7..demoScanned = 240..demoTotal = 1459; st.people.on = true;
    await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(find.text('עדכנו'), findsOneWidget); expect(find.text('סרקו עוד'), findsOneWidget); expect(find.byKey(const ValueKey('job-card')), findsNothing); // without a job, as before
    st..job = ScanJob(m: 'years', y: [2024], f: false, n: 120, d: 52, st: 'pause', t: 1)..notifyListeners(); await t.pumpAndSettle();
    expect(find.text('עדכנו'), findsNothing); expect(find.text('סרקו עוד'), findsNothing);
    expect(find.byKey(const ValueKey('job-note')), findsOneWidget); expect(find.byKey(const ValueKey('job-card')), findsOneWidget); expect(find.text('נותחו 52 מתוך 120 תמונות'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('job-resume'))); expect(st.calls, contains('continueJob'));
    await t.tap(find.byKey(const ValueKey('job-drop'))); await t.pumpAndSettle(); await t.tap(find.text('ביטול הסריקה')); await t.pumpAndSettle(); expect(st.calls, contains('cancelScan'));
  });

  testWidgets('the people toggle is disabled while a job exists', (t) async {
    phoneView(t); final st = demo(Stage.years); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
    expect(t.widget<Switch>(find.byType(Switch)).onChanged, isNotNull);
    st..job = ScanJob(m: 'all', y: [2024], f: true, n: 6, d: 2, st: 'pause', t: 1)..notifyListeners(); await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byType(Switch), 200, scrollable: find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)).first); await t.pumpAndSettle(); // the card above makes the list longer
    expect(t.widget<Switch>(find.byType(Switch)).onChanged, isNull);
  });
  // Two analyses at once (0.12.1): the loop keeps up to scanPar photos in flight.
  group('two at once', () {
    Future<ScanState> two(int n, {int par = 2}) async { final st = ScanState()..scanPar = par..stage = Stage.years; await st.loadYearsFrom([for (int i = 0; i < n; i++) demoShot(i, 2024)]); return st; }
    int stored(ScanState st, int i) => st.analyzed.where((s) => s.a.id == 'demo-$i').length;

    test('never more than two analyses in flight, and the two use slots 0 and 1', () async {
      final st = await two(5); final run = st.startScan('all'); await tick();
      expect(st.open, hasLength(2)); await drain(st, run);
      expect(st.maxInFlight, 2); expect(st.slots.toSet(), {0, 1}); expect(st.slotClash, isFalse); expect(st.calls, hasLength(5)); expect(st.cache!.shotIds, hasLength(5)); expect(st.rankCalls, 1);
    });

    test('scanPar 1 behaves as before', () async {
      final st = await two(3, par: 1); await drain(st, st.startScan('all'));
      expect(st.maxInFlight, 1); expect(st.slots, [0, 0, 0]); expect(st.cache!.shotIds, hasLength(3));
    });

    test('pause with two in flight', () async {
      final st = await two(6); final run = st.startScan('all'); await tick(); final a = [...st.open]; expect(a, hasLength(2));
      st.pauseScan(); st.finish(a[0]); await tick(); expect(st.awake.last, isTrue, reason: 'the other photo is still in work'); expect(st.calls, hasLength(2), reason: 'no third analysis while paused');
      st.finish(a[1]); await until<bool>(() async => st.awake.last, (v) => !v);
      expect(stored(st, a[0]), 1); expect(stored(st, a[1]), 1); expect(await cacheOnDisk(st), 2, reason: 'the pause save came after both were stored'); expect((await disk(st))!.d, 2); expect(st.calls, hasLength(2)); expect(st.open, isEmpty);
      st.resumeScan(); await drain(st, run);
      expect(st.cache!.shotIds, hasLength(6)); expect(st.calls, hasLength(6)); expect(st.maxInFlight, 2);
    });

    test('hold with two in flight', () async {
      final st = await two(6); final run = st.startScan('all'); await tick(); final a = [...st.open], j = st.job!;
      st.onLifecycle(AppLifecycleState.paused); st.finish(a[0]); st.finish(a[1]); await tick();
      expect(st.cache!.shotIds, isEmpty); expect(j.d, 0); expect(st.open, isEmpty, reason: 'held: nothing new starts');
      st.onLifecycle(AppLifecycleState.resumed); await tick(); expect(st.open, a, reason: 'the two thrown-away photos are analysed again first');
      await drain(st, run);
      for (final i in a) { expect(st.calls.where((c) => c == 'analyze:$i').length, 2); }
      for (int i = 0; i < 6; i++) { expect(stored(st, i), 1); }
      expect(j.d, 6); expect(st.slotClash, isFalse);
    });

    test('cancel with two in flight', () async {
      final st = await two(6); final run = st.startScan('all'); await tick(); final a = [...st.open];
      await st.cancelScan(); st.finish(a[0]); await tick(); expect(st.calls, hasLength(2)); st.finish(a[1]); await run;
      expect(stored(st, a[0]), 1); expect(stored(st, a[1]), 1); expect(st.calls, hasLength(2), reason: 'no further analysis'); expect(st.job, isNull); expect(await disk(st), isNull); expect(st.rankCalls, 0);
      final b = await two(6); final rb = b.scanAll(); await tick(); final c = [...b.open];
      await b.cancelScan(); b.finish(c[0]); b.finish(c[1]); expect(await rb, isFalse); expect(b.cache!.shotIds, hasLength(2)); expect(b.calls, hasLength(2));
    });

    for (final how in ['fails', 'throws']) {
      test('one $how while the other succeeds', () async {
        final st = await two(6); final run = st.startScan('all'); await tick(); final a = [...st.open];
        if (how == 'fails') { st.fail(a[0]); } else { st.boom(a[0]); } st.finish(a[1]); await tick();
        expect(st.failedIds, {'demo-${a[0]}'}); expect(stored(st, a[1]), 1); expect(stored(st, a[0]), 0); expect(st.job!.d, 2); expect(st.open, hasLength(2), reason: 'the scan goes on');
        await drain(st, run); expect(st.cache!.shotIds, hasLength(5)); expect(st.rankCalls, 1);
      });
    }

    test('odd count and a single photo', () async {
      for (final n in [3, 1]) {
        final st = await two(n); await drain(st, st.startScan('all'));
        expect(st.cache!.shotIds, hasLength(n)); expect(st.calls, hasLength(n)); expect(st.maxInFlight, n < 2 ? 1 : 2); expect(st.job, isNull); expect(st.rankCalls, 1);
      }
    });

    test('a killed scan resumes without the stored photos', () async {
      final st = await two(6); final g = st.gallery; unawaited(st.startScan('all')); await tick();
      for (int k = 0; k < 3; k++) { final i = st.open.first; if (k == 2) st.clock += 20000; st.finish(i); await tick(); } // the third finish is due for the 20 s save
      expect(st.open, hasLength(2), reason: 'two more in flight when the process dies');
      final f = (await disk(st))!; expect(f.d, 3); final stor = st.cache!.shotIds.toSet(); expect(stor, hasLength(3)); expect(await cacheOnDisk(st), 3);
      // the process dies here: st is dropped with two analyses open
      final c2 = ScanCache('${st.dir}/scan_cache.json'); await c2.load();
      final left = jobTodo(f, gallery: [for (final s in g) (id: s.a.id, year: s.year, created: s.a.createDateSecond ?? 0)], scanned: c2.shotIds.toSet());
      expect(left.toSet(), {for (final s in g) s.a.id}.difference(stor)); expect(left, hasLength(3));
      SharedPreferences.setMockInitialValues({'welcomed': true}); final st2 = ScanState(st.dir)..gallery = g; await st2.init();
      expect(st2.scanDone, 3); expect(st2.scanLeft, 3); await drain(st2, st2.continueJob());
      expect(st2.calls.map((c) => 'demo-${c.split(':')[1]}').toSet(), left.toSet());
    });

    test('time left comes from the pace of finished photos', () async {
      for (final (n, want) in [(40, 'נשארה פחות מדקה'), (230, 'נשארו בערך 2 דקות')]) {
        final st = await two(n); final run = st.startScan('all'); await tick();
        for (int k = 0; k < 15; k++) { st.clock += 1000; for (final i in [...st.open]) { st.finish(i); } await tick(); } // a pair every 1000 ms
        expect(st.job!.d, 30); expect(st.eta, want, reason: '${n - 30} left at 500 ms each');
        await drain(st, run);
      }
    });
    test('the 20 s checkpoint saves the job as it was when the cache copy was taken', () async {
      final st = ScanState(); final sc = _Slow('${st.dir}/scan_cache.json'); st..cache = sc..stage = Stage.years; await st.loadYearsFrom([for (int i = 0; i < 4; i++) demoShot(i, 2024)]);
      final run = st.startScan('all'); await tick(); final a = [...st.open]; expect(a, hasLength(2));
      sc.gate = Completer<void>(); st.clock += 20000; st.finish(a[0]); await tick(); // the checkpoint's cache write has its copy (one record) and waits
      st.finish(a[1]); await tick(); expect(st.job!.d, 2, reason: 'the second photo finished while the cache save was pending');
      sc.gate!.complete(); sc.gate = null; await tick();
      final f = (await disk(st))!; expect(f.d, await cacheOnDisk(st), reason: 'd on disk never counts a photo the cache file lacks'); expect(f.d, 1);
      await drain(st, run); expect(st.cache!.shotIds, hasLength(4));
    });
  });
}
