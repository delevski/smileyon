import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:smileyon_app/analyzer.dart';
import 'package:smileyon_app/bench.dart';
import 'package:smileyon_app/main.dart' show AppState;
import 'package:smileyon_app/people.dart';

/// A square face at ([l], [t]) of width [w] px; with [eyes] both eye landmarks (eligible from 40 px), without them never eligible.
RawFace rf(double l, double t, double w, {bool eyes = true}) => (l: l, t: t, r: l + w, b: t + w, yaw: 0, eyeL: eyes ? (x: l + w * .3, y: t + w * .4) : null, eyeR: eyes ? (x: l + w * .7, y: t + w * .4) : null, nose: null, mouthL: null, mouthR: null, smile: .8, eyes: .9);
const int kW = 2000, kH = 1500;
Int8List vec(int i) => Int8List.fromList([for (var k = 0; k < 128; k++) ((k * 31 + i * 17) % 200) - 100]);

/// One fake gallery (8 years x 30 photos, fictional ids), a fake analyser driven by [faces] and [hook], temp directories.
class Env {
  late Directory root, priv, pub; late Bench b;
  final calls = <({String run, int i, int slot, int par, DetCfg cfg})>[];
  final inflight = <String, int>{}, maxIn = <String, int>{}, waits = <Duration>[], logs = <String>[];
  List<RawFace> Function(String run, int i) faces = (run, i) => [rf(100, 100, 200)];
  /// Called inside an analysis before it fills the Shot: may throw, return false (the analysis fails) or null (go on).
  bool? Function(String run, int i)? hook;
  Future<void> Function(Duration d)? onWait;
  int Function(int i) hashOf = (i) => (i * 0x9E3779B1) & 0xFFFFFFFF; int Function(int i) sharpOf = (i) => 50;
  /// Overrides the Shot's tech after score(); smile and eyes of the Shot by position.
  double? Function(int i)? techOf; double? Function(int i) smOf = (i) => null, eyOf = (i) => null;
  /// false: the face model gave no records for the photo (faceRecs null). The vector of eligible face k (in eligibleFaces order).
  bool Function(String run, int i) recsOf = (run, i) => true;
  Int8List Function(String run, int i, int k) vecOf = (run, i, k) => vec(i);
  bool Function(String run, int i) quickOf = (run, i) => false;
  /// Non-null: detection failed with this text (analysis itself succeeds, no faces).
  String? Function(String run, int i) detErrOf = (run, i) => null;
  /// Fake Analyzer.timing: every analysis adds quick 1, large image 10, detection 100, people 1000 ms.
  int tn = 0, tq = 0, ti = 0, td = 0, tp = 0;
  void Function()? onTiming;
  ScanTiming timing() { onTiming?.call(); return _timing(); }
  ScanTiming _timing() => (n: tn, quickN: 0, base: 0, quick: tq, bigImg: ti, bigDet: td, people: tp);
  late List<Shot> gallery; int clk = 1000000;
  Env({int coolMs = 0, bool full = true}) {
    root = Directory.systemTemp.createTempSync('bench_t'); priv = Directory('${root.path}/docs')..createSync(); pub = Directory('${root.path}/ext')..createSync();
    gallery = [for (var y = 0; y < 8; y++) for (var i = 0; i < 30; i++) Shot(AssetEntity(id: 'gal-${2015 + y}-$i', typeInt: 1, width: 4000, height: 3000), DateTime(2015 + y, 3, 1).add(Duration(hours: i)))];
    b = Bench(priv: priv, pub: pub, analyze: fake, list: () async => [...gallery], nowMs: () => clk += 7, rss: () => 100 << 20, coolMs: coolMs, full: () async => full, frames: (cb) => () {}, wait: (d) async { waits.add(d); await onWait?.call(d); }, log: logs.add, timing: timing);
  }
  /// A second Bench over the same files (it becomes [b], so the fake analyser follows it).
  Bench fresh() => b = Bench(priv: priv, pub: pub, analyze: fake, list: () async => [...gallery], nowMs: () => clk += 7, rss: () => 100 << 20, coolMs: 0, full: () async => true, frames: (cb) => () {}, wait: (d) async {}, log: logs.add, timing: timing);
  void drop(String name) { for (final x in ['$name.json', '$name.private.json']) { final f = File('${priv.path}/bench/$x'); if (f.existsSync()) f.deleteSync(); } }
  void dispose() { try { root.deleteSync(recursive: true); } catch (_) {} }
  Future<bool> fake(Shot s, {DetCfg cfg = DetCfg.product, int slot = 0, FacesOut? onFaces}) async {
    final run = b.runName!, i = b.sample!.indexOf(s.a.id);
    calls.add((run: run, i: i, slot: slot, par: cfg.par, cfg: cfg));
    inflight[run] = (inflight[run] ?? 0) + 1; maxIn[run] = math.max(maxIn[run] ?? 0, inflight[run]!);
    try {
      await Future<void>.delayed(Duration.zero); await Future<void>.delayed(Duration.zero);
      final h = hook?.call(run, i); if (h == false) return false;
      s.sharp = sharpOf(i); s.expo = 60; s.hash = hashOf(i); tn++; tq += 1; ti += 10; td += 100; tp += 1000;
      final de = detErrOf(run, i);
      if (de != null) { s.detErr = de; s.dw = 0; s.dh = 0; s.faces = 0; s.smile = null; s.eyes = null; s.faceRecs = null; s.score(); return true; }
      final raws = faces(run, i); s.detErr = null; s.dw = kW; s.dh = kH; s.faces = raws.length; s.smile = smOf(i); s.eyes = eyOf(i);
      final el = eligibleFaces(raws);
      s.faceRecs = recsOf(run, i) ? [for (var k = 0; k < el.length; k++) FaceRec(b: normBox(el[k].l, el[k].t, el[k].r, el[k].b, kW, kH), e: vecOf(run, i, k), q: 1)] : null;
      onFaces?.call(raws, kW, kH, quickOf(run, i)); s.score(); final t = techOf?.call(i); if (t != null) s.tech = t;
      return true;
    } finally { inflight[run] = inflight[run]! - 1; }
  }
  File run(String name) => File('${priv.path}/bench/$name.json');
  Map<String, dynamic> runJson(String name) => jsonDecode(run(name).readAsStringSync()) as Map<String, dynamic>;
  Map<String, dynamic> export() => jsonDecode(File('${pub.path}/bench/export.json').readAsStringSync()) as Map<String, dynamic>;
  Map<String, dynamic> cmp(Map<String, dynamic> ex, String name) => ((ex['runs'] as List).firstWhere((r) => r['name'] == name) as Map)['cmp'] as Map<String, dynamic>;
}

const phase1 = ['ref-a', 's1536', 's1280', 's1024', 'noquick-2048', 'p2-2048', 'p3-2048', 'ref-b'];
const kMissing = 'תמונה מהמדגם נמחקה מהגלריה, ההרצה נעצרה';
const kLocked = 'אי אפשר לשנות את הגודל אחרי שהרצות שלב 2 התחילו', kNeedP1 = 'קודם השלימו את כל הרצות שלב 1';
/// A vector for fictional person [p]: 100 on dims [32p, 32p+32), 0 elsewhere, so two persons are orthogonal.
Int8List pvec(int p) => Int8List.fromList([for (var k = 0; k < 128; k++) k ~/ 32 == p ? 100 : 0]);
/// Every key the export may hold: settings, counts, timings, per-photo figures by position, comparison figures. No id, name of a photo, box, crop or vector.
const kAllowed = {
  'v', 'photos', 'runs', 'name', 'phase', 'cfg', 'px', 'accurate', 'minFace', 'quickPass', 'par', 'start', 'end', 'wallMs', 'timing', 'n', 'quickN', 'base', 'quick', 'bigImg', 'bigDet', 'people',
  'rssMax', 'frames', 'worstMs', 'over32', 'errors', 'faces', 'eligible', 'ms', 'qk', 'fc', 'ec', 'err',
  'noVec', 'cmp', 'refEl', 'elLost', 'unkLost', 'unkElLost', 'unkFound', 'unkFoundEl', 'found', 'foundEl', 'lost', 'lostEl', 'added', 'addedEl', 'missed', 'missedEl', 'falseN', 'falseEl', 'markedF', 'markedFEl', 'markedN', 'unmarked', 'pairN', 'pairChange', 'simN', 'simMean', 'simP10',
  'marks', 'disputed', 'asked', 'marked', 'orphanMarks', 'real', 'realEl', 'mf', 'mn', 'mu', 'dup', 'all', 'g3', 'groups', 'skipped', 'savedMs', 'savedBigMs', 'differ', 'worse', 'peopleLose', 'peopleUnder3',
};

void collectKeys(Object? j, Set<String> out) { if (j is Map) { for (final e in j.entries) { out.add(e.key as String); collectKeys(e.value, out); } } else if (j is List) { for (final x in j) { collectKeys(x, out); } } }

void main() {
  late Env e;
  tearDown(() => e.dispose());

  test('kBenchRuns is the planned queue', () {
    e = Env();
    expect([for (final r in kBenchRuns) r.name], [...phase1, 'mf04-B', 'fast-B', 'noquick-B', 'p2-B', 'p3-B', 'ref-c', 'noquick-p2', 'p2-c', 'noquick-c', 'ref-d']);
    final m = {for (final r in kBenchRuns) r.name: r};
    expect([m['s1280']!.cfg.px, m['noquick-2048']!.cfg.quickPass, m['p3-2048']!.cfg.par, m['mf04-B']!.cfg.minFace, m['fast-B']!.cfg.accurate, m['ref-c']!.phase], [1280, false, 3, 0.04, false, 2]);
  });

  test('phase 3: planned has ref-a first only while it is missing; runQueue(3) needs no phase 1 and no best size', () async {
    e = Env(); await e.b.prepare();
    expect([for (final r in e.b.planned(3)) r.name], ['ref-a', 'noquick-p2', 'p2-c', 'noquick-c', 'ref-d']);
    expect(e.b.planned(3).first.phase, 1);
    final m = {for (final r in kBenchRuns) r.name: r};
    expect([m['noquick-p2']!.cfg.quickPass, m['noquick-p2']!.cfg.par, m['p2-c']!.cfg.par, m['p2-c']!.cfg.quickPass, m['noquick-c']!.cfg.quickPass, m['noquick-c']!.cfg.par, m['ref-d']!.cfg.par, m['ref-d']!.phase], [false, 2, 2, true, false, 1, 1, 3]);
    expect(e.b.phase1Done, false); expect(e.b.bestPx, null);
    await e.b.runQueue(3);
    expect(e.b.finished, containsAll(['ref-a', 'noquick-p2', 'p2-c', 'noquick-c', 'ref-d'])); expect(e.b.msg, 'השלב הסתיים');
    expect(e.runJson('ref-a')['phase'], 1); expect(e.runJson('p2-c')['phase'], 3);
    expect([for (final r in e.b.planned(3)) r.name], ['noquick-p2', 'p2-c', 'noquick-c', 'ref-d']);
    expect(e.b.planned(1).any((r) => r.name == 'ref-d'), false);
  });

  Map<String, Object?> snap(Directory d) => {for (final f in d.listSync(recursive: true).whereType<File>()) f.path: f.readAsStringSync()};

  test('newSample moves every file of the current sample to bench/old-<hash>, writes a large sample and resets the state', () async {
    e = Env(); await e.b.prepare(); await e.b.runQueue(1); await e.b.setBest(1280);
    final old = e.b.sample!, h = sampleHash(old), dir = '${e.priv.path}/bench'; File('$dir/ref-x.other.json').writeAsStringSync('{}'); File('${e.pub.path}/export.json').writeAsStringSync('{"x":1}');
    expect(File('$dir/best.json').existsSync(), true);
    expect(await e.b.newSample(), true);
    expect(e.b.sample!.length, 200); expect(e.b.sampleMin, 2000); expect(e.b.bestPx, null); expect(e.b.finished, isEmpty); expect(e.b.foreign, isEmpty); expect(e.b.msg, 'המדגם הוחלף'); expect(e.b.answered, 0); expect(e.b.otherSample, false);
    final nj = jsonDecode(File('$dir/sample.json').readAsStringSync()) as Map; expect(nj['min'], 2000); expect(nj['v'], 1); expect((nj['ids'] as List).length, 200);
    expect(File('$dir/ref-a.json').existsSync(), false); expect(File('$dir/best.json').existsSync(), false);
    for (final n in ['ref-a.json', 'ref-a.private.json', 'ref-b.json', 'sample.json', 'best.json', 'ref-x.other.json']) { expect(File('$dir/old-$h/$n').existsSync(), true, reason: n); }
    expect((jsonDecode(File('$dir/old-$h/sample.json').readAsStringSync()) as Map)['ids'], old);
    expect(File('${e.pub.path}/export.json').readAsStringSync(), '{"x":1}');
    // names are free again: a fresh Bench sees the new sample and no runs; the planned phase 3 starts with ref-a
    final b2 = e.fresh(); expect(await b2.prepare(), true); expect(b2.sampleMin, 2000); expect(b2.finished, isEmpty); expect(b2.otherSample, false); expect(b2.planned(3).first.name, 'ref-a');
    // a second replacement whose old hash folder exists gets -2
    await b2.runQueue(3); final h2 = sampleHash(b2.sample!); Directory('$dir/old-$h2').createSync();
    expect(await b2.newSample(), true); expect(Directory('$dir/old-$h2-2').existsSync(), true); expect(File('$dir/old-$h2-2/ref-a.json').existsSync(), true);
  });

  test('newSample with too few large photos changes nothing on disk', () async {
    e = Env(); await e.b.prepare(); await e.b.runQueue(1); final before = snap(e.priv), sm = e.b.sample, fin = e.b.finished;
    e.gallery = [for (final s in e.gallery) Shot(AssetEntity(id: s.a.id, typeInt: 1, width: 4000, height: 1999), s.date)];
    expect(await e.b.newSample(), false); expect(e.b.msg, kBenchNoLarge); expect(e.b.msg, 'אין בגלריה מספיק תמונות גדולות לבניית המדגם');
    expect(snap(e.priv), before); expect(e.b.sample, sm); expect(e.b.finished, fin); expect(e.b.sampleMin, null);
    // fewer than 200 candidates (only some are large)
    final g = [...e.gallery]; e.gallery = [for (var i = 0; i < g.length; i++) Shot(AssetEntity(id: g[i].a.id, typeInt: 1, width: i < 150 ? 4000 : 800, height: 3000), g[i].date)];
    expect(await e.b.newSample(), false); expect(snap(e.priv), before);
    expect(await e.b.newSample(minShort: 3001), false); expect(snap(e.priv), before);
  });

  test('newSample is refused while a run is in progress and without full access; orientation does not matter', () async {
    e = Env(); await e.b.prepare(); final b = e.b; var r = true; var m = '';
    e.hook = (run, i) { if (i == 3 && b.running) { e.hook = null; b.newSample().then((v) { r = v; m = b.msg; }); } return null; };
    await b.runQueue(1); expect(r, false); expect(m, isNotEmpty); expect(b.sampleMin, null); expect(b.sample!.length, 200);
    expect(Directory('${e.priv.path}/bench').listSync().whereType<Directory>(), isEmpty); expect(b.finished, phase1);
    e.dispose(); e = Env(full: false); expect(await e.b.newSample(), false); expect(e.b.msg, kBenchNeedFull);
    e.dispose(); e = Env(); e.gallery = [for (final s in e.gallery) Shot(AssetEntity(id: s.a.id, typeInt: 1, width: 2100, height: 4000), s.date)]; expect(await e.b.newSample(), true);
  });

  test('newSample holds the replacing flag: while the listing is open every action is refused and nothing is written; success says so', () async {
    e = Env(); await e.b.prepare(); await e.b.runQueue(1); final gate = Completer<void>(); final before = snap(e.priv);
    final b = Bench(priv: e.priv, pub: e.pub, analyze: e.fake, list: () async { await gate.future; return [...e.gallery]; }, nowMs: () => 1, rss: () => 1, coolMs: 0, full: () async => true, frames: (cb) => () {}, wait: (d) async {}, log: (_) {});
    e.b = b; await b.prepare(); final f = b.newSample(); await Future<void>.delayed(Duration.zero);
    expect(b.replacing, true);
    await b.runQueue(3); expect(b.running, false); expect(e.calls.where((c) => c.run == 'ref-d'), isEmpty);
    await b.setBest(1280); await b.writeExport(); await b.mark(0, [0, 0, 1, 1], 'f'); expect(await b.newSample(), false);
    expect(snap(e.priv), before); expect(File('${e.pub.path}/export.json').existsSync(), false);
    gate.complete(); expect(await f, true); expect(b.replacing, false); expect(b.msg, 'המדגם הוחלף'); expect(b.sampleMin, 2000);
  });

  test('a failure while replacing resets the memory; prepare then refuses to start another sample over run files without sample.json', () async {
    e = Env(); await e.b.prepare(); await e.b.runQueue(1); final dir = '${e.priv.path}/bench', h = sampleHash(e.b.sample!);
    Directory('$dir/sample.json.tmp').createSync(); // the final write of the new sample.json cannot succeed
    expect(await e.b.newSample(), false); expect(e.b.msg, 'החלפת המדגם נכשלה'); expect(e.b.replacing, false);
    expect(e.b.sample, null); expect(e.b.finished, isEmpty); expect(e.b.bestPx, null); expect(e.b.sampleMin, null);
    expect(File('$dir/old-$h/sample.json').existsSync(), true); expect(File('$dir/old-$h/ref-a.json').existsSync(), true); expect(File('$dir/sample.json').existsSync(), false);
    Directory('$dir/sample.json.tmp').deleteSync(); expect(await e.b.prepare(), true); expect(e.b.sample!.length, 200); // nothing of the old runs is left in bench/
    // run files but no sample.json: refused, files untouched
    e.dispose(); e = Env(); await e.b.prepare(); await e.b.runQueue(1);
    File('${e.priv.path}/bench/sample.json').deleteSync(); final before = snap(e.priv);
    final b2 = e.fresh(); expect(await b2.prepare(), false); expect(b2.msg, 'קובץ המדגם חסר, אי אפשר להמשיך'); expect(b2.sample, null); expect(snap(e.priv), before);
  });

  test('a queue phase writes one complete file per run and skips finished runs on the next call', () async {
    e = Env();
    expect(await e.b.prepare(), true); expect(e.b.sample!.length, 200);
    await e.b.runQueue(1);
    expect(e.b.finished, phase1); expect(e.b.running, false);
    for (final n in phase1) {
      final j = e.runJson(n); expect((j['photos'] as List).length, 200); expect(j['name'], n);
      expect(File('${e.priv.path}/bench/$n.private.json').existsSync(), true);
      expect(j['end'] as int, greaterThan(j['start'] as int)); expect(j['rssMax'], 100 << 20); expect((j['frames'] as Map).keys.toSet(), {'n', 'worstMs', 'over32'});
    }
    expect(Directory('${e.priv.path}/bench').listSync().where((f) => f.path.endsWith('.tmp')), isEmpty);
    expect(e.calls.length, 8 * 200);
    expect([for (final c in e.calls.where((c) => c.run == 'ref-a')) c.i], List.generate(200, (i) => i)); // the sample in order
    await e.b.runQueue(1);
    expect(e.calls.length, 8 * 200);
    // a new Bench over the same files sees the same finished runs and the same sample
    final b2 = Bench(priv: e.priv, pub: e.pub, analyze: e.fake, list: () async => e.gallery, full: () async => true, frames: (cb) => () {}, coolMs: 0, log: (_) {});
    expect(await b2.prepare(), true); expect(b2.sample, e.b.sample); expect(b2.finished, phase1);
  });

  test('stop in the middle of a run leaves no file for it; the next runQueue starts it from photo 0', () async {
    e = Env(); await e.b.prepare();
    e.hook = (run, i) { if (run == 's1536' && i == 50) e.b.stop(); return null; };
    await e.b.runQueue(1);
    expect(e.b.finished, ['ref-a']); expect(e.run('s1536').existsSync(), false); expect(e.b.running, false); expect(e.b.msg, isNotEmpty);
    expect(e.calls.where((c) => c.run == 's1536').length, 51); // the photo in flight ends, nothing after it
    e.hook = null; final before = e.calls.length;
    await e.b.runQueue(1);
    final again = e.calls.sublist(before);
    expect(again.first.run, 's1536'); expect(again.first.i, 0); expect(again.where((c) => c.run == 'ref-a'), isEmpty);
    expect(e.b.finished, phase1);
  });

  test('stop with a reason: stopping until the photo in flight ends, then the reason in msg', () async {
    e = Env(); await e.b.prepare(); String? during; bool? stoppingDuring;
    e.hook = (run, i) { if (run == 's1536' && i == 50) { e.b.stop('סיבה לדוגמה'); during = e.b.msg; stoppingDuring = e.b.stopping; } return null; };
    await e.b.runQueue(1);
    expect(during, isNot('סיבה לדוגמה')); expect(stoppingDuring, isTrue); expect(e.b.msg, 'סיבה לדוגמה'); expect(e.b.stopping, isFalse); expect(e.b.running, isFalse);
    expect(e.run('s1536').existsSync(), false);
  });

  test('leaving the app during a run discards that run; the queue waits, then after a full cool-down runs it again from photo 0 and ends the phase', () async {
    e = Env(coolMs: 2000); await e.b.prepare(); final st = AppState()..useBench(e.b);
    var away = false, waitsAtBack = -1, waitsAtRedo = -1; final msgAway = <String>{}; var startedAway = 0;
    e.hook = (run, i) {
      if (away) startedAway++;
      if (run == 's1536' && i == 40) st.onLifecycle(AppLifecycleState.inactive); // inactive is not leaving
      if (run == 's1536' && i == 50 && waitsAtBack < 0) { st.onLifecycle(AppLifecycleState.hidden); st.onLifecycle(AppLifecycleState.paused); away = true; }
      if (run == 's1536' && i == 0 && waitsAtBack >= 0 && waitsAtRedo < 0) waitsAtRedo = e.waits.length;
      return null;
    };
    var awayWaits = 0;
    e.onWait = (d) async { if (!away) return; msgAway.add(e.b.msg); if (++awayWaits == 3) { st.onLifecycle(AppLifecycleState.inactive); st.onLifecycle(AppLifecycleState.resumed); away = false; waitsAtBack = e.waits.length; } };
    await e.b.runQueue(1);
    expect(e.b.finished, phase1, reason: 'the phase completed without another tap'); expect(e.b.running, false); expect(e.b.msg, 'השלב הסתיים');
    final s15 = [for (final c in e.calls.where((c) => c.run == 's1536')) c.i];
    expect(s15.length, 51 + 200, reason: 'inactive at photo 40 did not stop it; leaving at 50 did, after the photo in flight'); expect(s15.sublist(51), List.generate(200, (i) => i));
    expect(startedAway, 0, reason: 'nothing started while away (the photo in flight had started before)'); expect(msgAway, {kBenchLeft});
    expect(waitsAtRedo - waitsAtBack, 2, reason: 'a full cool-down (2 x 1 s) after the app came back');
    expect((e.runJson('s1536')['photos'] as List).length, 200);
  });

  test('leaving the app during a cool-down discards nothing; the next run starts only once the app is back and the cool-down has elapsed', () async {
    e = Env(coolMs: 3000); await e.b.prepare(); final st = AppState()..useBench(e.b);
    var away = false, n = 0, startedAway = 0, awayWaits = 0;
    e.hook = (run, i) { if (away) startedAway++; return null; };
    e.onWait = (d) async {
      if (e.b.runName == 's1536' && e.b.cooling && !away && n == 0) { n++; st.onLifecycle(AppLifecycleState.paused); away = true; return; } // second cool-down, first second
      if (away && ++awayWaits == 6) { st.onLifecycle(AppLifecycleState.resumed); away = false; }
    };
    await e.b.runQueue(1);
    expect(e.b.finished, phase1); expect(startedAway, 0); expect(e.calls.length, 8 * 200, reason: 'nothing discarded, nothing run twice'); expect(e.b.msg, 'השלב הסתיים');
    expect(awayWaits, 6);
  });

  test('stop while the queue waits for the app to come back ends the queue; hidden and detached count as leaving', () async {
    e = Env(); await e.b.prepare(); final st = AppState()..useBench(e.b); var away = false;
    e.hook = (run, i) { if (run == 's1536' && i == 50) { st.onLifecycle(AppLifecycleState.paused); away = true; } return null; };
    e.onWait = (d) async { if (away) e.b.stop(); };
    await e.b.runQueue(1);
    expect(e.b.running, false); expect(e.b.finished, ['ref-a']); expect(e.run('s1536').existsSync(), false); expect(e.b.msg, 'המדידה נעצרה');
    expect(e.calls.where((c) => c.run == 's1536').length, 51);
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.detached]) {
      st.onLifecycle(AppLifecycleState.resumed); e.drop('ref-b'); var gone = false, once = false; e.calls.clear();
      e.hook = (run, i) { if (run == 'ref-b' && i == 5 && !once) { st.onLifecycle(s); gone = true; once = true; } return null; };
      e.onWait = (d) async { if (gone) { st.onLifecycle(AppLifecycleState.resumed); gone = false; } };
      await e.b.runQueue(1); expect(e.calls.where((c) => c.run == 'ref-b').length, 6 + 200, reason: '$s'); expect(e.b.finished, phase1);
    }
  });

  test('the cool-down shows how long it has waited', () async {
    e = Env(coolMs: 5000); await e.b.prepare(); final seen = <int>[];
    e.onWait = (d) async { e.clk += d.inMilliseconds; if (e.b.cooling) seen.add(e.b.coolSec); };
    e.hook = (run, i) { if (run == 'ref-a' && i == 0) e.b.stop(); return null; };
    await e.b.runQueue(1);
    expect(seen.first, 0); expect(seen.last, 4); expect(e.b.coolSec, 0);
  });

  test('run files carry the sample hash; runs of another sample (or without a hash) are left out and run again', () async {
    e = Env(); await e.b.prepare(); await e.b.runQueue(1);
    final h = e.runJson('ref-a')['sh']; expect(h, isA<String>()); expect((h as String).isNotEmpty, true);
    for (final id in e.b.sample!) { expect(h.contains(id), false); }
    expect(e.runJson('ref-b')['sh'], h);
    final j1 = e.runJson('s1536')..['sh'] = 'ffff'; e.run('s1536').writeAsStringSync(jsonEncode(j1));
    final j2 = e.runJson('s1280')..remove('sh'); e.run('s1280').writeAsStringSync(jsonEncode(j2));
    final b2 = e.fresh(); expect(await b2.prepare(), true);
    expect(b2.finished, [for (final n in phase1) if (n != 's1536' && n != 's1280') n]); expect(b2.foreign, ['s1536', 's1280']); expect(b2.msg, kBenchForeign); expect(b2.phase1Done, false);
    await b2.writeExport(); expect([for (final r in e.export()['runs'] as List) r['name']], b2.finished);
    e.calls.clear(); await b2.runQueue(1);
    expect({for (final c in e.calls) c.run}.toList(), ['s1536', 's1280']); expect(b2.finished, phase1); expect(b2.foreign, isEmpty); expect(e.runJson('s1536')['sh'], h);
  });

  test('marks and the best size belong to the sample: with another or no hash they are ignored, kept on disk, and the screen line says so', () async {
    e = Env(); await e.b.prepare(); e.faces = (run, i) => run == 's1024' && i == 3 ? [] : [rf(100, 100, 200)]; await e.b.runQueue(1);
    final d = e.b.disputes().single; await e.b.mark(d.photo, d.box, 'f'); await e.b.setBest(1536);
    final orig = [...e.b.sample!], h = sampleHash(orig), mf = File('${e.priv.path}/bench/marks.json'), bf = File('${e.priv.path}/bench/best.json');
    expect(jsonDecode(mf.readAsStringSync())['sh'], h); expect(jsonDecode(bf.readAsStringSync())['sh'], h);
    var b2 = e.fresh(); await b2.prepare(); expect([b2.answered, b2.bestPx, b2.otherSample], [1, 1536, false]); // same sample: loaded
    // another sample: the order of the ids changes the hash
    final sf = File('${e.priv.path}/bench/sample.json'), ids = [...orig.reversed];
    sf.writeAsStringSync(jsonEncode({'v': 1, 'ids': ids}));
    final m0 = mf.readAsStringSync(), b0 = bf.readAsStringSync();
    b2 = e.fresh(); await b2.prepare();
    expect([b2.answered, b2.bestPx, b2.otherSample, b2.msg], [0, null, true, kBenchForeign]); expect(b2.disputes(), isEmpty);
    expect(mf.readAsStringSync(), m0); expect(bf.readAsStringSync(), b0); // not deleted
    // files without a hash are ignored the same way
    mf.writeAsStringSync('{"v":1,"m":[{"i":3,"b":[0.05,0.06,0.15,0.2],"v":"f"}]}'); bf.writeAsStringSync('{"v":1,"px":1280}');
    sf.writeAsStringSync(jsonEncode({'v': 1, 'ids': orig})); b2 = e.fresh(); await b2.prepare();
    expect([b2.answered, b2.bestPx, b2.otherSample], [0, null, true]); expect(b2.finished, phase1, reason: 'the runs are of this sample');
    // a new answer or size does not lose the old file: it moves aside before the new one is written
    await b2.setBest(1280); expect(jsonDecode(bf.readAsStringSync())['sh'], h); expect(File('${e.priv.path}/bench/best.other.json').readAsStringSync(), '{"v":1,"px":1280}');
    final dd = b2.disputes().single; await b2.mark(dd.photo, dd.box, 'n'); expect(jsonDecode(mf.readAsStringSync())['sh'], h);
    expect(File('${e.priv.path}/bench/marks.other.json').existsSync(), true);
  });

  test('leaving during the final write of a run: that run is saved, the next one is not treated as cut', () async {
    e = Env(coolMs: 1000); await e.b.prepare(); final st = AppState()..useBench(e.b); var once = false; final msgs = <String>{};
    e.onTiming = () { if (e.b.runName == 's1536' && e.b.done == 200 && !once) { once = true; st.onLifecycle(AppLifecycleState.paused); st.onLifecycle(AppLifecycleState.resumed); } };
    e.onWait = (d) async => msgs.add(e.b.msg);
    await e.b.runQueue(1);
    expect(once, true); expect(e.run('s1536').existsSync(), true); expect(e.b.finished, phase1); expect(e.calls.length, 8 * 200);
    expect(e.waits.length, 8, reason: 'one cool-down per run, no extra one'); expect(msgs.contains(kBenchLeft), false); expect(e.b.msg, 'השלב הסתיים');
  });

  test('refEl and elLost: a face found but no longer eligible is lost for recognition; a photo with an error is left out for that run', () async {
    e = Env(); await e.b.prepare();
    // photo 3: s1024 finds the face without eyes (not eligible); 4: s1024 misses it (marked f); 5: s1024 detection error; 6: never eligible in any run
    e.faces = (run, i) => [if (!(run == 's1024' && i == 4)) rf(100, 100, 200, eyes: !(i == 6 || (run == 's1024' && i == 3)))];
    e.detErrOf = (run, i) => run == 's1024' && i == 5 ? 'FaceDetectorError: fictional' : null;
    await e.b.runQueue(1); final d = e.b.disputes(); expect(d.single.photo, 4); await e.b.mark(4, d.single.box, 'f');
    await e.b.writeExport(); final ex = e.export(), c = e.cmp(ex, 's1024'), r = e.cmp(ex, 'ref-a');
    expect([c['refEl'], c['elLost'], c['missed'], c['missedEl']], [198, 2, 1, 1]);
    expect([r['refEl'], r['elLost']], [199, 0]); expect(e.cmp(ex, 's1536')['elLost'], 0);
  });

  test('unanswered disputed faces: lost and found against the reference, for best and worst case', () async {
    e = Env(); await e.b.prepare();
    // s1280 misses the eligible face of 7 (no answer), 8 (u), 9 (f), 10 (n); adds an eligible face in 11 (no answer) and a non-eligible one in 12 (u)
    e.faces = (run, i) => [if (!(run == 's1280' && i >= 7 && i <= 10)) rf(100, 100, 200), if (run == 's1280' && i == 11) rf(1200, 600, 200), if (run == 's1280' && i == 12) rf(1200, 600, 60, eyes: false)];
    await e.b.runQueue(1);
    final d = e.b.disputes(); expect(d.map((x) => x.photo).toSet(), {7, 8, 9, 10, 11, 12});
    for (final x in d) { final v = const {8: 'u', 9: 'f', 10: 'n', 12: 'u'}[x.photo]; if (v != null) await e.b.mark(x.photo, x.box, v); }
    await e.b.writeExport(); final ex = e.export(), c = e.cmp(ex, 's1280');
    expect([c['unkLost'], c['unkElLost'], c['unkFound'], c['unkFoundEl'], c['elLost'], c['refEl']], [2, 2, 2, 1, 1, 197]);
    for (final n in ['ref-a', 's1536']) { final o = e.cmp(ex, n); expect([o['unkLost'], o['unkElLost'], o['unkFound'], o['unkFoundEl'], o['elLost'], o['refEl']], [0, 0, 0, 0, 0, 197], reason: n); }
  });

  test('answered counts the stored marks', () async {
    e = Env(); await e.b.prepare(); await e.b.runQueue(1);
    expect(e.b.answered, 0); await e.b.mark(0, [0.05, 0.05, 0.15, 0.2], 'f'); await e.b.mark(1, [0.05, 0.05, 0.15, 0.2], 'n'); expect(e.b.answered, 2);
    await e.b.unmarkLast(); expect(e.b.answered, 1);
  });

  test('a missing sample photo stops the run with the Hebrew message and saves nothing', () async {
    e = Env(); await e.b.prepare();
    final gone = e.b.sample![10]; e.gallery.removeWhere((s) => s.a.id == gone);
    await e.b.runQueue(1);
    expect(e.b.msg, kMissing); expect(e.calls, isEmpty); expect(e.b.finished, isEmpty);
    expect([for (final f in Directory('${e.priv.path}/bench').listSync()) f.path.split('/').last], ['sample.json']);
  });

  test('par 3 keeps at most 3 analyses in flight and uses slots 0, 1, 2', () async {
    e = Env(); await e.b.prepare(); await e.b.runQueue(1);
    Set<int> slots(String r) => {for (final c in e.calls.where((c) => c.run == r)) c.slot};
    expect(e.maxIn['p3-2048'], 3); expect(slots('p3-2048'), {0, 1, 2});
    expect(e.maxIn['p2-2048'], 2); expect(slots('p2-2048'), {0, 1});
    for (final r in ['ref-a', 's1536', 'noquick-2048', 'ref-b']) { expect(e.maxIn[r], 1); expect(slots(r), {0}); }
    expect(e.calls.where((c) => c.run == 'p3-2048').map((c) => c.par).toSet(), {3});
    expect((e.runJson('p3-2048')['photos'] as List).length, 200);
  });

  test('an analysis that throws is stored as an error and is not a lost face', () async {
    e = Env(); await e.b.prepare();
    e.hook = (run, i) { if (run == 's1280' && i == 7) throw StateError('boom'); if (run == 's1280' && i == 8) return false; return null; };
    await e.b.runQueue(1);
    final ph = e.runJson('s1280')['photos'] as List;
    expect(ph[7]['err'], contains('boom')); expect(ph[7]['f'], isEmpty); expect(ph[8]['err'], isNotNull); expect(ph[9]['err'], isNull);
    await e.b.writeExport();
    final ex = e.export(), r = (ex['runs'] as List).firstWhere((r) => r['name'] == 's1280') as Map;
    expect(r['errors'], 2); expect((r['err'] as List)[7], true); expect((r['err'] as List)[6], false);
    expect(e.cmp(ex, 's1280')['lost'], 0); expect(e.cmp(ex, 's1280')['found'], 198);
    expect(e.b.disputes(), isEmpty); // an error never makes a face disputed by itself
  });

  test('the run never touches scan_cache.json, faces.json or scan_job.json in priv', () async {
    e = Env();
    final prot = {for (final n in ['scan_cache.json', 'faces.json', 'scan_job.json']) n: File('${e.priv.path}/$n')..writeAsStringSync('{"keep":"$n"}')};
    final mt = {for (final x in prot.entries) x.key: x.value.lastModifiedSync()};
    await e.b.prepare(); e.faces = (run, i) => run == 's1024' && i == 3 ? [] : [rf(100, 100, 200)];
    await e.b.runQueue(1); final d = e.b.disputes(); await e.b.mark(d.first.photo, d.first.box, 'f'); await e.b.setBest(1280); await e.b.writeExport();
    for (final x in prot.entries) { expect(x.value.readAsStringSync(), '{"keep":"${x.key}"}'); expect(x.value.lastModifiedSync(), mt[x.key]); }
    expect({for (final f in e.priv.listSync()) f.path.split('/').last}, {'scan_cache.json', 'faces.json', 'scan_job.json', 'bench'});
  });

  test('export has no asset id, no box and no vector', () async {
    e = Env(); await e.b.prepare();
    e.faces = (run, i) => run == 's1024' && i == 3 ? [] : [rf(100, 100, 200), if (i.isEven) rf(900, 300, 30, eyes: false)];
    await e.b.runQueue(1); final d = e.b.disputes(); await e.b.mark(d.first.photo, d.first.box, 'f'); await e.b.writeExport();
    final text = File('${e.pub.path}/bench/export.json').readAsStringSync();
    for (final s in e.gallery) { expect(text.contains(s.a.id), false, reason: 'asset id in export'); }
    expect(text.contains('gal-'), false);
    final keys = <String>{}; final ex = jsonDecode(text); collectKeys(ex, keys);
    expect(keys.difference(kAllowed), isEmpty, reason: 'keys outside the allow-list: ${keys.difference(kAllowed)}');
    for (final k in ['b', 'box', 'e', 'vec', 'id', 'ids', 'sample', 'sh']) { expect(keys.contains(k), false); }
    // per photo, indexed by position: 200 entries per array
    final r0 = (ex['runs'] as List).first as Map; for (final k in ['ms', 'qk', 'fc', 'ec', 'err']) { expect((r0[k] as List).length, 200); }
    expect((r0['fc'] as List)[0], 2); expect((r0['ec'] as List)[0], 1); expect((r0['fc'] as List)[1], 1);
    // the same text in the log, between the markers
    final bi = e.logs.indexOf('SMYBENCH-BEGIN'), ei = e.logs.indexOf('SMYBENCH-END'); expect(bi, greaterThanOrEqualTo(0)); expect(ei, greaterThan(bi));
    expect(e.logs.sublist(bi + 1, ei).join(), text);
    for (final l in e.logs) { expect(l.contains('gal-'), false); }
    // embeddings are only in the private files
    final pj = File('${e.priv.path}/bench/ref-a.private.json').readAsStringSync(); expect(pj, contains(base64Encode(vec(0).buffer.asUint8List())));
    expect(e.run('ref-a').readAsStringSync().contains(base64Encode(vec(0).buffer.asUint8List())), false);
  });

  test('disputes are capped at 300, eligible first, then by width', () async {
    e = Env(); await e.b.prepare();
    // ref-a alone finds two faces per photo: an eligible one on the left (40+i px) and a non-eligible one on the right (50+i px, no eyes)
    e.faces = (run, i) => run == 'ref-a' ? [rf(100, 100, 40.0 + i), rf(1200, 100, 50.0 + i, eyes: false)] : [];
    await e.b.runQueue(1);
    final d = e.b.disputes(); expect(d.length, 300);
    expect(d.take(200).every((x) => x.box[0] < 0.5), true); expect(d.skip(200).every((x) => x.box[0] > 0.5), true);
    double w(List<double> b) => b[2] - b[0];
    for (var k = 1; k < 200; k++) { expect(w(d[k].box), lessThanOrEqualTo(w(d[k - 1].box))); }
    for (var k = 201; k < 300; k++) { expect(w(d[k].box), lessThanOrEqualTo(w(d[k - 1].box))); }
    expect(d.first.photo, 199);
    await e.b.mark(d.first.photo, d.first.box, 'u');
    final d2 = e.b.disputes(); expect(d2.length, 299); expect(d2.any((x) => x.photo == d.first.photo && x.face == d.first.face), false); expect(d2.first.photo, d[1].photo);
    await e.b.unmarkLast(); expect(e.b.disputes().length, 300);
  });

  test('missed and false counts follow the marks', () async {
    e = Env(); await e.b.prepare();
    // s1024 misses face A (eligible) in photo 3 and adds face B (not eligible) in photo 4
    e.faces = (run, i) => run == 's1024' && i == 3 ? [] : [rf(100, 100, 200), if (run == 's1024' && i == 4) rf(1500, 900, 60, eyes: false)];
    await e.b.runQueue(1);
    final d = e.b.disputes(); expect(d.length, 2);
    final a = d.firstWhere((x) => x.photo == 3), bb = d.firstWhere((x) => x.photo == 4);
    await e.b.mark(a.photo, a.box, 'f'); await e.b.mark(bb.photo, bb.box, 'n'); expect(e.b.disputes(), isEmpty);
    await e.b.writeExport(); var ex = e.export();
    final c = e.cmp(ex, 's1024');
    expect([c['lost'], c['lostEl'], c['added'], c['addedEl']], [1, 1, 1, 0]);
    expect([c['missed'], c['missedEl'], c['falseN'], c['falseEl'], c['markedF'], c['unmarked']], [1, 1, 1, 0, 1, 0]);
    final r = e.cmp(ex, 'ref-a'); expect([r['missed'], r['falseN'], r['lost'], r['added']], [0, 0, 0, 0]);
    expect((ex['marks'] as Map)['marked'], 2); expect((ex['marks'] as Map)['disputed'], 2);
    await e.b.unmarkLast(); await e.b.writeExport(); ex = e.export();
    expect(e.cmp(ex, 's1024')['falseN'], 0); expect(e.cmp(ex, 's1024')['unmarked'], 1); expect(e.b.disputes().single.photo, 4);
    // a fresh Bench reads the marks back
    final b2 = Bench(priv: e.priv, pub: e.pub, analyze: e.fake, list: () async => e.gallery, full: () async => true, frames: (cb) => () {}, coolMs: 0, log: (_) {});
    await b2.prepare(); expect(b2.disputes().single.photo, 4);
  });

  test('phase 2 does not start without bestPx; with best 2048 it runs only mf04-B, fast-B and ref-c', () async {
    e = Env(); await e.b.prepare(); await e.b.runQueue(1); e.calls.clear();
    await e.b.runQueue(2);
    expect(e.calls, isEmpty); expect(e.b.msg, 'קודם סמנו פנים ובחרו גודל'); expect(e.b.bestPx, isNull);
    await e.b.setBest(2048); expect(e.b.bestPx, 2048);
    await e.b.runQueue(2);
    expect({for (final c in e.calls) c.run}.toList(), ['mf04-B', 'fast-B', 'ref-c']);
    final mf = e.calls.firstWhere((c) => c.run == 'mf04-B').cfg; expect([mf.px, mf.minFace, mf.accurate], [2048, 0.04, true]);
    expect(e.calls.firstWhere((c) => c.run == 'fast-B').cfg.accurate, false);
    expect(e.runJson('mf04-B')['cfg']['px'], 2048);
    final b2 = Bench(priv: e.priv, pub: e.pub, analyze: e.fake, list: () async => e.gallery, full: () async => true, frames: (cb) => () {}, coolMs: 0, log: (_) {});
    await b2.prepare(); expect(b2.bestPx, 2048);
  });

  test('phase 2 with a smaller best size runs all six with that size, the reference at 2048', () async {
    e = Env(); await e.b.prepare(); await e.b.runQueue(1); e.calls.clear(); e.maxIn.clear(); await e.b.setBest(1280); await e.b.runQueue(2);
    expect({for (final c in e.calls) c.run}.toList(), ['mf04-B', 'fast-B', 'noquick-B', 'p2-B', 'p3-B', 'ref-c']);
    for (final c in e.calls) { expect(c.cfg.px, c.run == 'ref-c' ? 2048 : 1280); }
    expect(e.calls.firstWhere((c) => c.run == 'noquick-B').cfg.quickPass, false); expect(e.maxIn['p3-B'], 3);
  });

  test('the runner waits while the hold file exists', () async {
    e = Env(coolMs: 2000); await e.b.prepare();
    final hold = File('${e.pub.path}/bench/hold')..createSync(recursive: true);
    var holdWaits = 0; List<Duration>? atFirst;
    e.onWait = (d) async { if (d == const Duration(seconds: 5) && ++holdWaits == 3) hold.deleteSync(); };
    e.hook = (run, i) { atFirst ??= [...e.waits]; if (run == 'ref-a' && i == 0) e.b.stop(); return null; };
    await e.b.runQueue(1);
    expect(atFirst, [const Duration(seconds: 1), const Duration(seconds: 1), const Duration(seconds: 5), const Duration(seconds: 5), const Duration(seconds: 5)]);
  });

  test('a limited gallery access or too small a gallery: prepare fails with its Hebrew line', () async {
    e = Env(full: false); expect(await e.b.prepare(), false); expect(e.b.msg, 'נדרשת גישה לכל התמונות');
    e.dispose(); e = Env(); e.gallery = e.gallery.take(150).toList(); expect(await e.b.prepare(), false); expect(e.b.msg, 'במדגם צריכות להיות 200 תמונות לפחות');
    expect(File('${e.priv.path}/bench/sample.json').existsSync(), false);
  });

  test('matched faces: same vectors give similarity 1 and no changed pairs; person ids are in the private file only', () async {
    e = Env(); await e.b.prepare(); await e.b.runQueue(1); await e.b.writeExport();
    final c = e.cmp(e.export(), 's1536');
    expect([c['simN'], c['pairN'], c['pairChange'], c['lost'], c['added']], [200, 200, 0, 0, 0]); expect(c['simMean'] as double, closeTo(1, 1e-9)); expect(c['simP10'] as double, closeTo(1, 1e-9));
    final pv = jsonDecode(File('${e.priv.path}/bench/s1536.private.json').readAsStringSync()) as Map;
    final f0 = ((pv['photos'] as List)[0] as List).single as Map; expect(f0.keys.toSet(), {'f', 'e', 'p'}); expect(f0['p'], isA<int>()); expect(f0['p'], greaterThanOrEqualTo(0));
    expect(e.runJson('s1536').containsKey('people'), true);
  });

  test('duplicate simulation on the reference: groups, skipped photos, groups of 3 or more', () async {
    e = Env(); e.hashOf = (i) => i <= 2 ? 7 : (i == 10 || i == 11) ? 99 : (i * 0x9E3779B1) & 0xFFFFFFFF; e.sharpOf = (i) => i == 1 ? 70 : 50;
    await e.b.prepare(); await e.b.runQueue(1); await e.b.writeExport();
    final d = e.export()['dup'] as Map, all = d['all'] as Map, g3 = d['g3'] as Map;
    expect([all['groups'], all['skipped'], g3['groups'], g3['skipped']], [2, 3, 1, 2]);
    expect(all['differ'], 0); expect(all['savedMs'], isA<int>()); expect(all['peopleLose'], isA<int>());
  });

  test('Bench.enabled is the negation of kReleaseMode', () { e = Env(); expect(Bench.enabled, !kReleaseMode); });

  // ---- fix round 1 ----

  test('setBest refuses before phase 1 is complete, and runQueue(2) does nothing then', () async {
    e = Env(); await e.b.prepare();
    await e.b.setBest(1280); expect(e.b.msg, kNeedP1); expect(e.b.bestPx, isNull); expect(File('${e.priv.path}/bench/best.json').existsSync(), false);
    e.hook = (run, i) { if (run == 's1280' && i == 3) e.b.stop(); return null; };
    await e.b.runQueue(1); expect(e.b.finished, ['ref-a', 's1536']); e.hook = null;
    await e.b.setBest(1280); expect(e.b.msg, kNeedP1); expect(e.b.bestPx, isNull);
    // a best.json written by hand does not let phase 2 start either
    File('${e.priv.path}/bench/best.json').writeAsStringSync('{"v":1,"px":1280,"sh":"${sampleHash(e.b.sample!)}"}');
    final b2 = e.fresh(); await b2.prepare(); expect(b2.bestPx, 1280); e.calls.clear();
    await b2.runQueue(2); expect(e.calls, isEmpty); expect(b2.msg, kNeedP1); expect(b2.finished, ['ref-a', 's1536']);
  });

  test('setBest refuses a new size once a phase-2 run file exists; the same size again is fine', () async {
    e = Env(); await e.b.prepare(); await e.b.runQueue(1);
    await e.b.setBest(1536); expect(e.b.msg, ''); expect(e.b.bestPx, 1536);
    await e.b.setBest(1280); expect(e.b.bestPx, 1280); await e.b.setBest(1536); expect(e.b.bestPx, 1536); // free while no -B run finished
    e.hook = (run, i) { if (run == 'fast-B' && i == 0) e.b.stop(); return null; };
    await e.b.runQueue(2); expect(e.b.finished, [...phase1, 'mf04-B']);
    await e.b.setBest(1280); expect(e.b.msg, kLocked); expect(e.b.bestPx, 1536);
    expect(jsonDecode(File('${e.priv.path}/bench/best.json').readAsStringSync())['px'], 1536);
    await e.b.setBest(1536); expect(e.b.msg, ''); expect(e.b.bestPx, 1536);
    e.hook = null; e.calls.clear(); await e.b.runQueue(2);
    expect({for (final c in e.calls) c.run}.toList(), ['fast-B', 'noquick-B', 'p2-B', 'p3-B', 'ref-c']);
    for (final c in e.calls) { expect(c.cfg.px, c.run == 'ref-c' ? 2048 : 1536); }
  });

  test('prepare deletes leftover tmp files in the bench directory', () async {
    e = Env(); await e.b.prepare();
    final t1 = File('${e.priv.path}/bench/ref-a.json.tmp')..writeAsStringSync('{'), t2 = File('${e.priv.path}/bench/marks.json.tmp')..writeAsStringSync('x');
    final keep = File('${e.priv.path}/bench/notes.txt')..writeAsStringSync('k');
    expect(await e.fresh().prepare(), true);
    expect(t1.existsSync(), false); expect(t2.existsSync(), false); expect(keep.existsSync(), true); expect(e.b.finished, isEmpty);
  });

  test('a mark lands on the face shown, also when a run finishes between disputes() and mark(); earlier marks re-attach', () async {
    e = Env(); await e.b.prepare();
    // photo 5: ref-a finds P (left), s1280 finds Q (right), s1536 finds R (middle); photo 6: ref-a P, s1280 Q. No other faces.
    e.faces = (run, i) => i == 5 || i == 6 ? [if (run == 'ref-a') rf(100, 100, 200), if (run == 's1280') rf(1500, 100, 200), if (run == 's1536' && i == 5) rf(800, 100, 200)] : [];
    await e.b.runQueue(1);
    e.drop('s1536'); final b2 = e.fresh(); await b2.prepare(); expect(b2.finished.contains('s1536'), false);
    final d = b2.disputes(); expect(d.length, 4);
    final q5 = d.firstWhere((x) => x.photo == 5 && x.box[0] > 0.7), q6 = d.firstWhere((x) => x.photo == 6 && x.box[0] > 0.7);
    expect(q5.face, 1);
    await b2.mark(q6.photo, q6.box, 'n'); // given before the run: must re-attach afterwards
    await b2.runQueue(1); expect(b2.finished, phase1);
    final after = b2.disputes(); expect(after.firstWhere((x) => x.photo == 5 && x.box[0] > 0.7).face, 2); // the union index moved
    await b2.mark(q5.photo, q5.box, 'n');
    expect(b2.disputes().where((x) => x.box[0] > 0.7), isEmpty);
    await b2.writeExport(); final ex = e.export();
    expect(e.cmp(ex, 's1280')['falseN'], 2); expect(e.cmp(ex, 's1536')['falseN'], 0); expect(e.cmp(ex, 's1536')['markedN'], 2);
    expect((ex['marks'] as Map)['orphanMarks'], 0); expect((ex['marks'] as Map)['asked'], 2);
  });

  test('the cap is a total: orphaned marks still count; export carries asked, unmarked and orphanMarks', () async {
    e = Env(); await e.b.prepare();
    e.faces = (run, i) => run == 'ref-a' ? [rf(100, 100, 40.0 + i), rf(1200, 100, 50.0 + i, eyes: false)] : [];
    await e.b.runQueue(1);
    final d = e.b.disputes(); expect(d.length, 300); expect(d[0].photo, 199); expect(d[1].photo, 198);
    await e.b.mark(d[0].photo, d[0].box, 'f'); await e.b.mark(d[1].photo, d[1].box, 'n');
    expect(e.b.disputes().length, 298);
    // ref-a again, now finding the left face of photo 199 elsewhere: the mark given for it attaches to nothing
    e.drop('ref-a'); e.faces = (run, i) => run == 'ref-a' ? [rf(i == 199 ? 700 : 100, i == 199 ? 900 : 100, 40.0 + i), rf(1200, 100, 50.0 + i, eyes: false)] : [];
    final b2 = e.fresh(); await b2.prepare(); await b2.runQueue(1); expect(b2.finished, phase1);
    expect(b2.disputes().length, 298); // 399 unmarked disputed faces, 300 - 2 answers
    await b2.writeExport(); final m = e.export()['marks'] as Map;
    expect([m['disputed'], m['asked'], m['marked'], m['unmarked'], m['orphanMarks']], [400, 2, 1, 399, 1]);
  });

  test('real and realEl: undisputed faces plus disputed ones marked f', () async {
    e = Env(); await e.b.prepare();
    // 0, 1: eligible, every run; 2: not eligible, every run (3 undisputed, 2 eligible); 3: eligible, ref-a only; 4: not eligible, s1280 only;
    // 5: eligible, s1024 only; 6: eligible, s1536 only. Marks: 3 f, 4 f, 5 n, 6 none -> real 5, realEl 3.
    e.faces = (run, i) => switch (i) {
      0 || 1 => [rf(100, 100, 200)], 2 => [rf(100, 100, 200, eyes: false)],
      3 => [if (run == 'ref-a') rf(100, 100, 200)], 4 => [if (run == 's1280') rf(100, 100, 200, eyes: false)],
      5 => [if (run == 's1024') rf(100, 100, 200)], 6 => [if (run == 's1536') rf(100, 100, 200)], _ => <RawFace>[] };
    await e.b.runQueue(1);
    final d = e.b.disputes(); expect(d.map((x) => x.photo).toSet(), {3, 4, 5, 6});
    for (final x in d) { if (x.photo != 6) await e.b.mark(x.photo, x.box, x.photo == 5 ? 'n' : 'f'); }
    await e.b.writeExport(); final ex = e.export(), m = ex['marks'] as Map;
    expect([m['real'], m['realEl'], m['disputed'], m['marked'], m['unmarked'], m['asked'], m['mf'], m['mn']], [5, 3, 4, 3, 1, 3, 2, 1]);
    final c = e.cmp(ex, 's1280'); expect([c['missed'], c['missedEl'], c['falseN']], [1, 1, 0]);
    final r = e.cmp(ex, 'ref-a'); expect([r['missed'], r['missedEl']], [1, 0]);
  });

  test('real counts every face when only the reference has finished', () async {
    e = Env(); await e.b.prepare();
    e.faces = (run, i) => i < 4 ? [rf(100, 100, 200), if (i == 0) rf(1200, 100, 60, eyes: false)] : [];
    e.hook = (run, i) { if (run == 's1536' && i == 0) e.b.stop(); return null; };
    await e.b.runQueue(1); expect(e.b.finished, ['ref-a']);
    await e.b.writeExport(); final m = e.export()['marks'] as Map;
    expect([m['real'], m['realEl'], m['disputed'], m['asked'], m['unmarked'], m['orphanMarks']], [5, 4, 0, 0, 0, 0]);
  });

  test('people and changed pairs are null when the private file is missing or corrupt, and changed pairs when under 2 faces match', () async {
    e = Env(); await e.b.prepare(); await e.b.runQueue(1);
    File('${e.priv.path}/bench/s1536.private.json').deleteSync(); File('${e.priv.path}/bench/s1280.private.json').writeAsStringSync('{not json');
    final b3 = e.fresh(); await b3.prepare(); await b3.writeExport(); final ex = e.export();
    Map run(String n) => (ex['runs'] as List).firstWhere((r) => r['name'] == n) as Map;
    for (final n in ['s1536', 's1280']) { expect(run(n)['people'], isNull, reason: n); final c = e.cmp(ex, n); expect([c['pairChange'], c['simMean'], c['simP10']], [null, null, null], reason: n); expect([c['pairN'], c['simN']], [0, 0]); }
    expect(run('s1024')['people'], isA<int>()); expect(e.cmp(ex, 's1024')['pairChange'], 0);
    // one matched face only: no pairs to compare
    e.dispose(); e = Env(); await e.b.prepare(); e.faces = (run, i) => i == 0 ? [rf(100, 100, 200)] : []; await e.b.runQueue(1); await e.b.writeExport();
    final c1 = e.cmp(e.export(), 's1536'); expect(c1['pairN'], 1); expect(c1['pairChange'], isNull); expect(c1['simN'], 1); expect(c1['simMean'] as double, closeTo(1, 1e-9));
  });

  test('similarity and changed pairs with vectors that differ', () async {
    e = Env(); await e.b.prepare();
    // photos 0-9 person A, 10-19 person B in every run; s1536 gives the B faces A's vector (so it merges the two). No other faces.
    e.faces = (run, i) => i < 20 ? [rf(100, 100, 200)] : [];
    e.vecOf = (run, i, k) => pvec(i < 10 || run == 's1536' ? 0 : 1);
    await e.b.runQueue(1); await e.b.writeExport(); final ex = e.export();
    final c = e.cmp(ex, 's1536');
    expect([c['pairN'], c['simN']], [20, 20]);
    expect(c['pairChange'] as double, closeTo(100 / 190, 1e-9)); // 190 pairs, ref says same for 45 + 45, s1536 for all 190
    expect(c['simMean'] as double, closeTo(0.5, 1e-9)); expect(c['simP10'] as double, closeTo(0, 1e-9));
    final o = e.cmp(ex, 's1280'); expect(o['pairChange'], 0); expect(o['simMean'] as double, closeTo(1, 1e-9));
    Map run(String n) => (ex['runs'] as List).firstWhere((r) => r['name'] == n) as Map;
    expect(run('ref-a')['people'], 2); expect(run('s1536')['people'], 1);
  });

  test('noVec counts photos whose eligible faces got no records; a run with no model has null people, pairs and similarity', () async {
    e = Env(); await e.b.prepare();
    e.faces = (run, i) => i < 20 ? [rf(100, 100, 200)] : i < 25 ? [rf(100, 100, 30)] : []; // 20-24: faces too small to be eligible
    e.recsOf = (run, i) => !(run == 's1280' || (run == 's1024' && i == 5) || i >= 20);
    await e.b.runQueue(1); await e.b.writeExport(); final ex = e.export();
    Map run(String n) => (ex['runs'] as List).firstWhere((r) => r['name'] == n) as Map;
    expect(run('s1280')['noVec'], 20); expect(run('s1024')['noVec'], 1); expect(run('ref-a')['noVec'], 0);
    expect(run('s1280')['people'], isNull); final c = e.cmp(ex, 's1280'); expect([c['pairChange'], c['simMean'], c['simP10']], [null, null, null]);
    expect(run('s1024')['people'], isA<int>()); expect(e.cmp(ex, 's1024')['simN'], 19); expect(e.cmp(ex, 's1024')['pairChange'], isNotNull);
  });

  test('a photo settled by the quick pass and a photo with a detection error, through the fake analyser', () async {
    e = Env(); await e.b.prepare();
    e.quickOf = (run, i) => i == 2; e.detErrOf = (run, i) => run == 's1536' && i == 4 ? 'FaceDetectorError: fictional' : null;
    await e.b.runQueue(1);
    final ph = e.runJson('s1536')['photos'] as List;
    expect(ph[2]['q'], true); expect(ph[3]['q'], false);
    expect(ph[4]['err'], 'FaceDetectorError: fictional'); expect(ph[4]['af'], false); expect(ph[4]['f'], isEmpty); expect(ph[4]['w'], 0);
    await e.b.writeExport(); final ex = e.export(); final r = (ex['runs'] as List).firstWhere((r) => r['name'] == 's1536') as Map;
    expect((r['qk'] as List)[2], true); expect((r['qk'] as List).where((x) => x == true).length, 1);
    expect((r['err'] as List)[4], true); expect(r['errors'], 1); expect((r['fc'] as List)[4], 0);
    expect(e.cmp(ex, 's1536')['lost'], 0); expect(e.cmp(ex, 's1536')['found'], 199); expect(e.b.disputes(), isEmpty);
  });

  test('stop during a pool of 3 starts nothing more, leaves no file and the next call redoes the run', () async {
    e = Env(); await e.b.prepare(); var stopped = false, startedAfter = 0;
    e.hook = (run, i) { if (run == 'p3-2048' && stopped) startedAfter++; if (run == 'p3-2048' && i == 30 && !stopped) { stopped = true; e.b.stop(); } return null; };
    await e.b.runQueue(1);
    expect(e.b.finished, phase1.take(6)); expect(e.run('p3-2048').existsSync(), false); expect(File('${e.priv.path}/bench/p3-2048.private.json').existsSync(), false);
    expect(e.b.running, false); expect(e.b.msg, 'המדידה נעצרה');
    final n = e.calls.where((c) => c.run == 'p3-2048').length; expect(n, lessThanOrEqualTo(33)); expect(n, greaterThanOrEqualTo(31));
    expect(startedAfter, lessThanOrEqualTo(2)); // only the two already in flight finish
    expect(e.calls.where((c) => c.run == 'ref-b'), isEmpty);
    e.hook = null; final before = e.calls.length; await e.b.runQueue(1);
    expect(e.calls.sublist(before).first.run, 'p3-2048'); expect(e.calls.sublist(before).where((c) => c.run == 'p3-2048').length, 200); expect(e.b.finished, phase1);
  });

  test('duplicate simulation: exact figures on a hand-built sample', () async {
    e = Env();
    // groups by hash: A = 0,1,2 (3 photos); B = 10,11; C = 20,21. Skip keeper by sharpness: A 1, B 10, C 21. Product keeper by tech: A 2 (differs), B 10, C 20 (differs).
    e.hashOf = (i) => i <= 2 ? 7 : (i == 10 || i == 11) ? 99 : (i == 20 || i == 21) ? 0x55 : (i * 0x9E3779B1) & 0xFFFFFFFF;
    e.sharpOf = (i) => const {0: 50, 1: 70, 2: 60, 10: 55, 11: 50, 20: 50, 21: 80}[i] ?? 50;
    e.techOf = (i) => const {0: 10.0, 1: 20.0, 2: 90.0, 10: 80.0, 11: 10.0, 20: 70.0, 21: 30.0}[i];
    // A: skip keeper 1 has lower eyes than 2 (worse). C: skip keeper 21 has unknown eyes, 20 measured -> counts as worse.
    e.eyOf = (i) => const {1: .3, 2: .9, 20: .5}[i]; e.smOf = (i) => const {1: .5, 2: .5}[i];
    // people: P in 0, 2, 5, 6 (loses 2, drops to 2); Q in 11, 30, 31, 32 (loses 1, stays at 3); R in 40, 41, 42 (untouched).
    const per = {0: 0, 2: 0, 5: 0, 6: 0, 11: 1, 30: 1, 31: 1, 32: 1, 40: 2, 41: 2, 42: 2};
    e.faces = (run, i) => per.containsKey(i) ? [rf(100, 100, 200)] : [];
    e.vecOf = (run, i, k) => pvec(per[i]!);
    await e.b.prepare(); await e.b.runQueue(1); await e.b.writeExport();
    final ex = e.export(), d = ex['dup'] as Map, all = d['all'] as Map, g3 = d['g3'] as Map;
    expect((ex['runs'] as List).first['people'], 3);
    // every analysis adds 1 + 10 + 100 + 1000 ms of quick pass, large image, detection and people
    expect(all, {'groups': 3, 'skipped': 4, 'savedMs': 4 * 1111, 'savedBigMs': 4 * 110, 'differ': 2, 'worse': 2, 'peopleLose': 2, 'peopleUnder3': 1});
    expect(g3, {'groups': 1, 'skipped': 2, 'savedMs': 2 * 1111, 'savedBigMs': 2 * 110, 'differ': 1, 'worse': 1, 'peopleLose': 1, 'peopleUnder3': 1});
  });

  test('frames and memory never measured are null, not 0', () async {
    e = Env(); await e.b.prepare();
    e.b = Bench(priv: e.priv, pub: e.pub, analyze: e.fake, list: () async => [...e.gallery], rss: () => throw UnsupportedError('no rss'), coolMs: 0, full: () async => true, frames: (cb) => () {}, wait: (d) async {}, log: (_) {}, timing: e.timing);
    await e.b.prepare(); e.hook = (run, i) { if (run == 's1536' && i == 0) e.b.stop(); return null; };
    await e.b.runQueue(1); await e.b.writeExport();
    final r = (e.export()['runs'] as List).first as Map;
    expect(r['rssMax'], isNull); expect(r['frames'], {'n': 0, 'worstMs': null, 'over32': null});
  });
}
