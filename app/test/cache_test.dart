import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:smileyon_app/cache.dart';
import 'demo.dart';

// Demo data only: fictional ids and captions.
void main() {
  late Directory dir; late String path;
  setUp(() { dir = Directory.systemTemp.createTempSync(); path = '${dir.path}/scan_cache.json'; });
  tearDown(() { dir.deleteSync(recursive: true); });

  ScanCache filled() {
    final c = ScanCache(path);
    c.putShot('a', const ShotRec(m: 5, sharp: 70, expo: 60, faces: 2, hash: 123, smile: null, eyes: 0.8, faceArea: 0.1, fb: [0.1, 0.2, 0.5, 0.6]));
    c.putRank('a', RankRec(p: 'k', score: 90, faces: 2, smile: null, eyes: 70, caption: 'כיתוב הדגמה'));
    c.since = 1000;
    c.last = LastRun([2024], {2024: [LastPick('a', 'u/x/1.jpg', 5000)]});
    return c;
  }

  test('round trip', () async {
    await filled().save();
    final c = ScanCache(path); await c.load();
    final s = c.shot('a', 5)!;
    expect([s.m, s.sharp, s.expo, s.faces, s.hash, s.eyes, s.faceArea, s.fb], [5, 70, 60, 2, 123, 0.8, 0.1, [0.1, 0.2, 0.5, 0.6]]);
    expect(s.smile, isNull);
    final r = c.rank('a', 'k')!;
    expect([r.score, r.faces, r.eyes, r.caption], [90, 2, 70, 'כיתוב הדגמה']);
    expect(r.smile, isNull);
    expect(c.since, 1000);
    expect(c.last!.years, [2024]);
    expect(c.last!.picks[2024]!.single.id, 'a'); expect(c.last!.picks[2024]!.single.obj, 'u/x/1.jpg'); expect(c.last!.picks[2024]!.single.at, 5000);
  });
  test('shot is null when modified differs', () { final c = filled(); expect(c.shot('a', 6), isNull); expect(c.shot('a', 5), isNotNull); });
  test('rank is keyed by prompt', () { final c = filled(); expect(c.rank('a', 'other'), isNull); expect(c.rank('a', 'k')!.score, 90); });
  test('a file from 0.10 with a person in last and match scores in a rank loads; both are ignored', () async {
    File(path).writeAsStringSync(jsonEncode({'v': 1, 'an': kAnalysisVersion, 't': 7, 'shots': {}, 'ranks': {'a': {'p': 'k', 's': 88, 'f': 1, 'sm': 70, 'ey': 90, 'sc': '', 'c': 'כיתוב הדגמה', 'r': '', 'mt': {'x': 80}}},
        'last': {'years': [2024], 'person': 'x', 'picks': {'2024': [{'id': 'a', 'obj': null}]}}}));
    final c = ScanCache(path); await c.load();
    expect(c.rank('a', 'k')!.score, 88); expect(c.last!.years, [2024]); expect(c.last!.picks[2024]!.single.id, 'a');
    expect(missingRanks(['a', 'b'], c, 'k'), [1]);
    await c.save(); final j = jsonDecode(File(path).readAsStringSync()) as Map;
    expect((j['ranks'] as Map)['a'], isNot(contains('mt'))); expect(j['last'] as Map, isNot(contains('person')));
  });
  test('older analysis version drops shots but keeps ranks and last', () async {
    await filled().save();
    final j = jsonDecode(File(path).readAsStringSync()) as Map; j['an'] = 1; File(path).writeAsStringSync(jsonEncode(j));
    final c = ScanCache(path); await c.load();
    expect(c.shotCount, 0); expect(c.rank('a', 'k'), isNotNull); expect(c.last, isNotNull);
  });
  test('prune drops gone ids and last', () { final c = filled(); c.prune({'b'}); expect(c.shot('a', 5), isNull); expect(c.rank('a', 'k'), isNull); expect(c.last, isNull); });
  test('LastRun.filter drops gone picks but keeps every year of the run', () {
    LastRun mk() => LastRun([2024, 2023, 2022], {2024: [LastPick('a'), LastPick('b')], 2023: [LastPick('c')]});
    final f = mk().filter({'a'})!;
    expect(f.years, [2024, 2023, 2022], reason: 'years without picks (agent 429) stay so a later update retries them'); expect(f.picks.keys, [2024]); expect(f.picks[2024]!.length, 1);
    expect(mk().filter({}), isNull);
  });
  test('a pick saved without an upload time loads with obj but no time, and counts as expired', () async {
    await filled().save();
    final j = jsonDecode(File(path).readAsStringSync()) as Map; ((j['last'] as Map)['picks'] as Map)['2024'] = [{'id': 'a', 'obj': 'u/x/1.jpg'}]; File(path).writeAsStringSync(jsonEncode(j));
    final c = ScanCache(path); await c.load(); final p = c.last!.picks[2024]!.single;
    expect(p.obj, 'u/x/1.jpg'); expect(p.at, isNull); expect(liveObj(p.obj, p.at, 5000), isNull);
  });
  test('liveObj: an upload is trusted for 13 days, then treated as gone', () {
    const d = 86400;
    expect(liveObj('o', 1000, 1000), 'o'); expect(liveObj('o', 1000, 1000 + 13 * d - 1), 'o');
    expect(liveObj('o', 1000, 1000 + 13 * d), isNull); expect(liveObj('o', null, 1000), isNull); expect(liveObj(null, 1000, 1000), isNull);
  });
  test('overlapping saves are written one after the other; the file holds the latest data', () async {
    final c = ScanCache(path); final fs = <Future<void>>[];
    for (var i = 0; i < 5000; i++) { c.putShot('bulk$i', ShotRec(m: i, sharp: 1, expo: 1, faces: 0, hash: i)); } // a large file, so writes take long enough to overlap
    for (var i = 0; i < 20; i++) { c.putShot('s$i', ShotRec(m: i, sharp: 1, expo: 1, faces: 0, hash: i)); fs.add(c.save()); }
    await Future.wait(fs);
    final d = ScanCache(path); await d.load(); expect(d.shotCount, 5020); expect(File('$path.tmp').existsSync(), isFalse);
  });
  test('a shot record replaced with another modified time drops the cached rank; the same time keeps it', () {
    final c = filled();
    c.putShot('a', const ShotRec(m: 5, sharp: 1, expo: 1, faces: 0, hash: 1)); expect(c.rank('a', 'k'), isNotNull);
    c.putShot('a', const ShotRec(m: 6, sharp: 1, expo: 1, faces: 0, hash: 1)); expect(c.rank('a', 'k'), isNull);
    c.putRank('b', RankRec(p: 'k', score: 1, faces: 0)); c.dropRank('b'); expect(c.rank('b', 'k'), isNull);
  });
  for (final content in ['{"v":1,"shots":', '[]', '{"v":99}', null]) {
    test('bad file ${content ?? "missing"} loads empty', () async {
      if (content != null) File(path).writeAsStringSync(content);
      final c = ScanCache(path); await c.load();
      expect(c.shotCount, 0); expect(c.last, isNull); expect(c.since, 0); expect(c.rank('a', 'k'), isNull);
    });
  }
  test('leftover tmp garbage is harmless', () async {
    File('$path.tmp').writeAsStringSync('garbage{{');
    final c = ScanCache(path); await c.load(); expect(c.shotCount, 0);
    c.putShot('a', const ShotRec(m: 1, sharp: 1, expo: 1, faces: 0, hash: 1)); await c.save();
    final d = ScanCache(path); await d.load(); expect(d.shotCount, 1);
  });
  test('save into a missing directory does not throw', () async { final c = ScanCache('${dir.path}/nope/x.json'); c.putShot('a', const ShotRec(m: 1, sharp: 1, expo: 1, faces: 0, hash: 1)); await c.save(); });
  test('clear deletes the file', () async { final c = filled(); await c.save(); expect(File(path).existsSync(), isTrue); await c.clear(); expect(File(path).existsSync(), isFalse); expect(c.shotCount, 0); });
  test('the last run keeps whether its picks were ranked from chosen people; files without the flag load as not filtered', () async {
    final c = filled(); c.last = LastRun([2024], {2024: [LastPick('a')]}, filtered: true); await c.save();
    final d = ScanCache(path); await d.load(); expect(d.last!.filtered, isTrue); expect(d.last!.filter({'a'})!.filtered, isTrue, reason: 'filter keeps the flag');
    await filled().save(); final e = ScanCache(path); await e.load(); expect(e.last!.filtered, isFalse);
    expect(jsonDecode(File(path).readAsStringSync())['last'] as Map, isNot(contains('f')), reason: 'an unfiltered run writes the same json as 0.11.0');
  });
  test('failed analyses: counted per photo and modified time, given up after kFailTries, cleared by a good record, a version change, prune and clear', () async {
    final c = filled();
    expect(c.fails('x', 7), 0); c.putFail('x', 7); c.putFail('x', 7); expect(c.fails('x', 7), 2); expect(c.gaveUp('x', 7), isFalse);
    c.putFail('x', 7); expect(c.fails('x', 7), kFailTries); expect(c.gaveUp('x', 7), isTrue);
    expect(c.fails('x', 8), 0, reason: 'the photo changed'); expect(c.gaveUp('x', 8), isFalse);
    c.putFail('x', 8); expect(c.fails('x', 8), 1, reason: 'a changed photo starts over');
    c.putFail('y', 3); await c.save();
    final d = ScanCache(path); await d.load(); expect(d.fails('x', 8), 1); expect(d.fails('y', 3), 1); expect(d.shot('a', 5), isNotNull);
    d.putShot('y', const ShotRec(m: 3, sharp: 1, expo: 1, faces: 0, hash: 1)); expect(d.fails('y', 3), 0, reason: 'analysed after all');
    d.prune({'a'}); expect(d.fails('x', 8), 0);
    final j = jsonDecode(File(path).readAsStringSync()) as Map; j['an'] = 1; File(path).writeAsStringSync(jsonEncode(j));
    final e = ScanCache(path); await e.load(); expect(e.fails('x', 8), 0, reason: 'another analysis version measures again'); expect(e.rank('a', 'k'), isNotNull);
    final f = ScanCache(path)..putFail('z', 1); await f.clear(); expect(f.fails('z', 1), 0);
  });
  test('a cache file from 0.11.0 (no failures, no run flag) loads', () async {
    File(path).writeAsStringSync(jsonEncode({'v': 1, 'an': kAnalysisVersion, 't': 7, 'shots': {'a': {'m': 5, 'sh': 1, 'ex': 1, 'f': 0, 'h': 1, 'sm': null, 'ey': null, 'fa': 0, 'fb': null}}, 'ranks': {}, 'last': {'years': [2024], 'picks': {'2024': [{'id': 'a', 'obj': null}]}}}));
    final c = ScanCache(path); await c.load(); expect(c.shotCount, 1); expect(c.fails('a', 5), 0); expect(c.last!.filtered, isFalse);
  });
  test('pruneTooMuch: more than half and more than 50 records', () {
    Set<String> ids(int n) => {for (var i = 0; i < n; i++) 'p$i'};
    expect(pruneTooMuch(ids(200), ids(99)), isTrue); // 101 of 200 gone
    expect(pruneTooMuch(ids(200), ids(100)), isFalse); // exactly half
    expect(pruneTooMuch(ids(100), ids(0)), isTrue);
    expect(pruneTooMuch(ids(50), {}), isFalse, reason: '50 is not more than 50'); expect(pruneTooMuch(ids(51), {}), isTrue);
    expect(pruneTooMuch(const [], {}), isFalse); expect(pruneTooMuch(ids(1000), ids(900)), isFalse);
  });
  test('pruneCheck: a blocked drop is allowed when a later start sees one of the same size or larger', () {
    Set<String> ids(int n) => {for (var i = 0; i < n; i++) 'p$i'};
    expect(pruneCheck(ids(200), ids(80)), (ok: false, gone: 120));
    expect(pruneCheck(ids(200), ids(80), blockedBefore: 120).ok, isTrue); expect(pruneCheck(ids(200), ids(70), blockedBefore: 120).ok, isTrue, reason: 'larger');
    expect(pruneCheck(ids(200), ids(81), blockedBefore: 120).ok, isFalse, reason: 'smaller: not the same loss');
    expect(pruneCheck(ids(200), ids(150)), (ok: true, gone: 50)); expect(pruneCheck(ids(200), ids(80), blockedBefore: 0).ok, isFalse);
  });
  test('the blocked prune size is saved, read back as the value of an earlier start, and cleared by clear', () async {
    final c = filled(); expect(c.pruneBlocked, 0); c.pruneBlocked = 120; expect(c.pruneBlockedAtLoad, 0, reason: 'this start does not count'); await c.save();
    final d = ScanCache(path); await d.load(); expect(d.pruneBlocked, 120); expect(d.pruneBlockedAtLoad, 120);
    await d.clear(); expect(d.pruneBlocked, 0); expect(d.pruneBlockedAtLoad, 0);
    await filled().save(); expect(jsonDecode(File(path).readAsStringSync()) as Map, isNot(contains('pb')));
  });
  test('keepFailures: only a scan that analysed at least one photo counts its failures', () { expect(keepFailures(0), isFalse); expect(keepFailures(1), isTrue); });
  test('shortKey', () { expect(shortKey('abc'), shortKey('abc')); expect(shortKey('abc'), isNot(shortKey('abd'))); expect(shortKey('abc'), '1a47e90b'); });

  List<PhotoRef> photos() => [for (var i = 1000; i >= 1; i--) (id: 'p$i', created: i)];
  test('planScan since 0', () { final r = planScan(year: photos(), analyzed: {}, since: 0, perYear: 120); expect(r.length, 120); expect(r.first, 'p1000'); expect(r.toSet().length, 120); });
  test('planScan new first', () {
    final r = planScan(year: photos(), analyzed: {}, since: 990, perYear: 120);
    expect(r.length, 130); expect(r.take(10).toList(), [for (var i = 1000; i >= 991; i--) 'p$i']);
    expect(r.skip(10).toSet().intersection(r.take(10).toSet()), isEmpty);
  });
  test('planScan all analyzed', () { expect(planScan(year: photos(), analyzed: {for (final p in photos()) p.id}, since: 0, perYear: 120), isEmpty); });
  test('planScan caps new at 500', () { final r = planScan(year: photos(), analyzed: {}, since: 300, perYear: 120); expect(r.length, 620); expect(r.take(500).toList(), [for (var i = 1000; i >= 501; i--) 'p$i']); });
  test('planScan small year takes all', () { expect(planScan(year: photos().take(50).toList(), analyzed: {}, since: 0, perYear: 120).length, 50); });
  test('countNew', () { expect(countNew(photos: photos(), analyzed: {'p1000'}, since: 990), 9); expect(countNew(photos: photos(), analyzed: {'p1000'}, since: 0), 0); });
  test('missingRanks', () {
    final c = ScanCache(path); c.putRank('a', RankRec(p: 'k', score: 1, faces: 0));
    expect(missingRanks(['a', 'b', 'c'], c, 'k'), [1, 2]); expect(missingRanks(['a', 'b', 'c'], c, 'other'), [0, 1, 2]);
  });

  test('a cache of 20,000 records saves and loads back; prints the time of one save', () async {
    final c = ScanCache(path);
    for (int i = 0; i < 20000; i++) { c.putShot('demo-$i', demoShot(i, 2010 + i % 15).toRec()); } // fictional demo records
    final sw = Stopwatch()..start(); final data = jsonEncode({'shots': {for (final id in c.shotIds) id: c.shot(id, 0)!.toJson()}}); sw.stop(); // the encoding part of a save, as ScanCache._write builds it
    final sv = Stopwatch()..start(); await c.save(); sv.stop();
    // ignore: avoid_print
    print('20,000 records: JSON encoding ${sw.elapsedMilliseconds} ms (${data.length} chars), whole save (encode + write + rename) ${sv.elapsedMilliseconds} ms');
    final back = ScanCache(path); await back.load(); expect(back.shotCount, 20000);
  });
}
