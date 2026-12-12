import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:smileyon_app/analyzer.dart';
import 'package:smileyon_app/bench.dart';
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
  late List<Shot> gallery; int clk = 1000000;
  Env({int coolMs = 0, bool full = true}) {
    root = Directory.systemTemp.createTempSync('bench_t'); priv = Directory('${root.path}/docs')..createSync(); pub = Directory('${root.path}/ext')..createSync();
    gallery = [for (var y = 0; y < 8; y++) for (var i = 0; i < 30; i++) Shot(AssetEntity(id: 'gal-${2015 + y}-$i', typeInt: 1, width: 4000, height: 3000), DateTime(2015 + y, 3, 1).add(Duration(hours: i)))];
    b = Bench(priv: priv, pub: pub, analyze: fake, list: () async => [...gallery], nowMs: () => clk += 7, rss: () => 100 << 20, coolMs: coolMs, full: () async => full, frames: (cb) => () {}, wait: (d) async { waits.add(d); await onWait?.call(d); }, log: logs.add);
  }
  void dispose() { try { root.deleteSync(recursive: true); } catch (_) {} }
  Future<bool> fake(Shot s, {DetCfg cfg = DetCfg.product, int slot = 0, FacesOut? onFaces}) async {
    final run = b.runName!, i = b.sample!.indexOf(s.a.id);
    calls.add((run: run, i: i, slot: slot, par: cfg.par, cfg: cfg));
    inflight[run] = (inflight[run] ?? 0) + 1; maxIn[run] = math.max(maxIn[run] ?? 0, inflight[run]!);
    try {
      await Future<void>.delayed(Duration.zero); await Future<void>.delayed(Duration.zero);
      final h = hook?.call(run, i); if (h == false) return false;
      s.sharp = sharpOf(i); s.expo = 60; s.hash = hashOf(i);
      final raws = faces(run, i); s.dw = kW; s.dh = kH; s.faces = raws.length;
      s.faceRecs = [for (final f in eligibleFaces(raws)) FaceRec(b: normBox(f.l, f.t, f.r, f.b, kW, kH), e: vec(i), q: 1)];
      onFaces?.call(raws, kW, kH, false); s.score();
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
/// Every key the export may hold: settings, counts, timings, per-photo figures by position, comparison figures. No id, name of a photo, box, crop or vector.
const kAllowed = {
  'v', 'photos', 'runs', 'name', 'phase', 'cfg', 'px', 'accurate', 'minFace', 'quickPass', 'par', 'start', 'end', 'wallMs', 'timing', 'n', 'quickN', 'base', 'quick', 'bigImg', 'bigDet', 'people',
  'rssMax', 'frames', 'worstMs', 'over32', 'errors', 'faces', 'eligible', 'ms', 'qk', 'fc', 'ec', 'err',
  'cmp', 'found', 'foundEl', 'lost', 'lostEl', 'added', 'addedEl', 'missed', 'missedEl', 'falseN', 'falseEl', 'markedF', 'markedFEl', 'markedN', 'unmarked', 'pairN', 'pairChange', 'simN', 'simMean', 'simP10',
  'marks', 'disputed', 'asked', 'marked', 'mf', 'mn', 'mu', 'dup', 'all', 'g3', 'groups', 'skipped', 'savedMs', 'savedBigMs', 'differ', 'worse', 'peopleLose', 'peopleUnder3',
};

void collectKeys(Object? j, Set<String> out) { if (j is Map) { for (final e in j.entries) { out.add(e.key as String); collectKeys(e.value, out); } } else if (j is List) { for (final x in j) { collectKeys(x, out); } } }

void main() {
  late Env e;
  tearDown(() => e.dispose());

  test('kBenchRuns is the planned queue', () {
    e = Env();
    expect([for (final r in kBenchRuns) r.name], [...phase1, 'mf04-B', 'fast-B', 'noquick-B', 'p2-B', 'p3-B', 'ref-c']);
    final m = {for (final r in kBenchRuns) r.name: r};
    expect([m['s1280']!.cfg.px, m['noquick-2048']!.cfg.quickPass, m['p3-2048']!.cfg.par, m['mf04-B']!.cfg.minFace, m['fast-B']!.cfg.accurate, m['ref-c']!.phase], [1280, false, 3, 0.04, false, 2]);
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
    await e.b.runQueue(1); final d = e.b.disputes(); await e.b.mark(d.first.photo, d.first.face, 'f'); await e.b.setBest(1280); await e.b.writeExport();
    for (final x in prot.entries) { expect(x.value.readAsStringSync(), '{"keep":"${x.key}"}'); expect(x.value.lastModifiedSync(), mt[x.key]); }
    expect({for (final f in e.priv.listSync()) f.path.split('/').last}, {'scan_cache.json', 'faces.json', 'scan_job.json', 'bench'});
  });

  test('export has no asset id, no box and no vector', () async {
    e = Env(); await e.b.prepare();
    e.faces = (run, i) => run == 's1024' && i == 3 ? [] : [rf(100, 100, 200), if (i.isEven) rf(900, 300, 30, eyes: false)];
    await e.b.runQueue(1); final d = e.b.disputes(); await e.b.mark(d.first.photo, d.first.face, 'f'); await e.b.writeExport();
    final text = File('${e.pub.path}/bench/export.json').readAsStringSync();
    for (final s in e.gallery) { expect(text.contains(s.a.id), false, reason: 'asset id in export'); }
    expect(text.contains('gal-'), false);
    final keys = <String>{}; final ex = jsonDecode(text); collectKeys(ex, keys);
    expect(keys.difference(kAllowed), isEmpty, reason: 'keys outside the allow-list: ${keys.difference(kAllowed)}');
    for (final k in ['b', 'box', 'e', 'vec', 'id', 'ids', 'sample']) { expect(keys.contains(k), false); }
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
    await e.b.mark(d.first.photo, d.first.face, 'u');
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
    await e.b.mark(a.photo, a.face, 'f'); await e.b.mark(bb.photo, bb.face, 'n'); expect(e.b.disputes(), isEmpty);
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
    e = Env(); await e.b.prepare();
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
    e = Env(); await e.b.prepare(); await e.b.setBest(1280); await e.b.runQueue(2);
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
}
