import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:smileyon_app/analyzer.dart';
import 'package:smileyon_app/cache.dart';
import 'package:smileyon_app/main.dart';
import 'package:smileyon_app/people.dart';
import 'package:smileyon_app/score.dart';
import 'demo.dart';

// Demo data only: fictional shots (demoShot), ids and captions.
void main() {
  late Directory dir; late ScanCache c;
  setUp(() { dir = Directory.systemTemp.createTempSync(); c = ScanCache('${dir.path}/scan_cache.json'); });
  tearDown(() { dir.deleteSync(recursive: true); });

  List<Shot> shots(int n) => [for (var i = 0; i < n; i++) demoShot(i, 2024)..tech = i.toDouble()];
  void ranked(Shot s, int score, {int? smile = 80, int? eyes = 90, int faces = 1}) =>
      c.putRank(s.a.id, RankRec(p: 'k', score: score, faces: faces, smile: smile, eyes: eyes, caption: 'כיתוב הדגמה'));
  List<Pick> picks(List<Shot> cands, {People? people, required int keep}) => buildPicks(cands, [for (final s in cands) s.thumb!], c, 'k', people: people, keep: keep);

  // Demo shot [n] whose eligible faces are demo people [who] (synthetic vectors, see demoVector), with the given eyes per face.
  Shot faced(int n, List<int> who, {List<double>? eyes, int sharp = 70}) {
    final s = demoShot(n, 2024)..sharp = sharp..faces = who.length;
    s.faceRecs = [for (int k = 0; k < who.length; k++) FaceRec(b: [0.1 + k * 0.3, 0.2, 0.3 + k * 0.3, 0.5], e: quantize(demoVector(who[k], n)), smile: 0.7, eyes: eyes?[k] ?? 0.9, q: 100.0 - k)];
    s.score(); return s;
  }
  People peopleOf(List<Shot> ss) { final p = People(); for (final s in ss) { p.add(s.a.id, s.faceRecs!); } p.finish(); return p; }
  int idOf(People p, Shot s, int k) => s.faceRecs![k].p;

  group('rankCandidates', () {
    test('blinks go last, 23 at most', () {
      final all = shots(30); for (final s in all.where((s) => s.tech >= 25)) { s.eyes = 0.1; }
      final r = rankCandidates(all);
      expect(r.length, 23);
      expect(r.where((s) => s.tech >= 25), isEmpty);
      expect(r.first.tech, 24);
    });
    test('a year of blinks still has candidates', () {
      final all = shots(4); for (final s in all) { s.eyes = 0.1; }
      expect(rankCandidates(all).length, 4);
    });
  });

  group('rankCandidates with people', () {
    // Demo person 0 ("A") alone in 40 photos, demo person 1 ("B") alone in 3 low-sharpness photos (a chosen person counts from kMinFaces faces), 5 photos without faces.
    List<Shot> mixed() => [for (int i = 0; i < 40; i++) faced(i, [0], sharp: 90), for (int i = 40; i < 43; i++) faced(i, [1], sharp: 20), for (int i = 43; i < 48; i++) faced(i, [])..faces = 0..smile = null..eyes = null];
    test('A in 40 photos and B in 3, both chosen: 23 photos, all of B in', () {
      final all = mixed(), p = peopleOf(all), a = idOf(p, all[0], 0), b = idOf(p, all[40], 0); expect(a, isNot(b));
      p.choose({a, b});
      final r = rankCandidates(all, people: p);
      expect(r.length, 23); expect(r, containsAll([all[40], all[41], all[42]]));
      expect(r.every((s) => p.peopleIn(s.a.id).intersection({a, b}).isNotEmpty), isTrue);
    });
    test('only A chosen: no photo without A', () {
      final all = [...mixed(), faced(48, [1, 0])], p = peopleOf(all), a = idOf(p, all[0], 0); p.choose({a});
      final r = rankCandidates(all, people: p);
      expect(r.length, 23); expect(r.every((s) => p.peopleIn(s.a.id).contains(a)), isTrue);
    });
    test('nothing chosen, or no people: the 0.10 list', () {
      final all = mixed(); for (int i = 0; i < all.length; i++) { all[i].tech = (i * 37 % 48).toDouble(); } all[5].eyes = 0.1; all[7].dup = true;
      final old = orderCandidates(all.where((s) => !s.dup).toList()..sort((x, y) => y.tech.compareTo(x.tech)), (s) => isBlink(s.faces, s.eyes), 23);
      expect(rankCandidates(all), old); expect(rankCandidates(all, people: null), old); expect(rankCandidates(all, people: peopleOf(all)), old);
    });
    test('blinks follow the chosen faces only', () {
      // shot 0: A blinks, an unchosen person (2) has open eyes. Shot 1: A open, the other blinks. Both the sharpest.
      final x = faced(0, [0, 2], eyes: [0.1, 0.9], sharp: 100)..eyes = 0.9, y = faced(1, [0, 2], eyes: [0.9, 0.1], sharp: 99)..eyes = 0.1;
      final all = [x, y, for (int i = 2; i < 8; i++) faced(i, [0], sharp: 50), for (int i = 8; i < 12; i++) faced(i, [2], sharp: 50)], p = peopleOf(all), a = idOf(p, x, 0); p.choose({a});
      expect(faceSE(x, p).eyes, 0.1); expect(faceSE(y, p).eyes, 0.9);
      final r = rankCandidates(all, people: p);
      expect(r.first, y); expect(r.last, x); expect(r.length, 8);
    });
    test('faceSE: no chosen faces in the photo, or no people: the shot\'s own values', () {
      final all = [faced(0, [0]), faced(1, [1]), faced(2, [0]), faced(3, [0]), faced(4, [1]), faced(5, [1])], p = peopleOf(all); p.choose({idOf(p, all[0], 0)});
      final s = all[1]..smile = 0.33..eyes = 0.44;
      expect(faceSE(s, p), (smile: 0.33, eyes: 0.44)); expect(faceSE(s, null), (smile: 0.33, eyes: 0.44));
      expect(faceSE(all[0]..smile = 0.1..eyes = 0.2, People()), (smile: 0.1, eyes: 0.2));
    });
    test('faceSE over several chosen faces: smile mean, eyes minimum', () {
      final s = faced(0, [0, 1], eyes: [0.6, 0.8]); s.faceRecs = [for (final (i, f) in s.faceRecs!.indexed) FaceRec(b: f.b, e: f.e, smile: i == 0 ? 0.2 : 0.6, eyes: f.eyes, q: f.q)];
      final all = [s, faced(1, [0]), faced(2, [1]), faced(3, [0]), faced(4, [1])], p = peopleOf(all); p.choose({idOf(p, s, 0), idOf(p, s, 1)}); // three faces each (kMinFaces)
      final se = faceSE(s, p); expect(se.smile, closeTo(0.4, 1e-9)); expect(se.eyes, 0.6);
    });
  });

  group('buildPicks', () {
    test('scores from the cache, keep', () {
      final cs = shots(3); ranked(cs[0], 90); ranked(cs[1], 80); ranked(cs[2], 70);
      final p = picks(cs, keep: 2);
      expect(p.length, 2);
      expect(p.first.score, closeTo(88, 1e-9)); // 0.6*90 + 0.2*80 + 0.2*90
      expect(p.first.s, same(cs[0]));
      expect(p.first.thumb, same(cs[0].thumb));
      expect(p.first.r.caption, 'כיתוב הדגמה');
    });
    test('a candidate without a record is skipped', () {
      final cs = shots(2); ranked(cs[0], 90);
      final p = picks(cs, keep: 5);
      expect(p.map((x) => x.s), [cs[0]]);
    });
    test('with chosen people the device smile and eyes come from their faces', () {
      final s = faced(0, [0, 1], eyes: [0.2, 0.9])..smile = 0.9..eyes = 0.9, all = [s, faced(1, [0]), faced(2, [0])], pe = peopleOf(all); pe.choose({idOf(pe, s, 0)});
      c.putRank(s.a.id, RankRec(p: 'k', score: 90, faces: 0));
      expect(picks([s], people: pe, keep: 1).single.score, closeTo(finalScore(agentScore: 90, devSmile: 0.7, devEyes: 0.2, hasFaces: true), 1e-9));
      expect(picks([s], keep: 1).single.score, closeTo(finalScore(agentScore: 90, devSmile: 0.9, devEyes: 0.9, hasFaces: true), 1e-9));
    });
    test('agent blink dropped only while enough others remain', () {
      final cs = shots(4); ranked(cs[0], 90); ranked(cs[1], 85, eyes: 10); ranked(cs[2], 80); ranked(cs[3], 70);
      expect(picks(cs, keep: 3).map((x) => x.s), isNot(contains(cs[1])));
      expect(picks(cs, keep: 3).length, 3);
      expect(picks(cs, keep: 4).map((x) => x.s), contains(cs[1]));
    });
    test('agent eyes null is never a blink', () {
      final cs = shots(2); ranked(cs[0], 90, eyes: null); ranked(cs[1], 80);
      expect(picks(cs, keep: 1).map((x) => x.s), [cs[0]]);
    });
  });

  group('agent rows with faces 0 (the server sends omitted smile/eyes as 0)', () {
    test('device face + agent faces 0 + agent eyes 0: not dropped, scored with the device eyes', () {
      final cs = shots(4); for (final s in cs) { s.faces = 1; s.smile = 0.5; s.eyes = 0.8; }
      ranked(cs[0], 90, faces: 0, smile: 0, eyes: 0); ranked(cs[1], 85); ranked(cs[2], 80); ranked(cs[3], 70);
      final p = picks(cs, keep: 3);
      expect(p.map((x) => x.s), contains(cs[0]));
      expect(p.firstWhere((x) => x.s == cs[0]).score, closeTo(0.6 * 90 + 0.2 * 50 + 0.2 * 80, 1e-9));
    });
    test('restorePicks scores the same way', () async {
      final s = shots(1).single..faces = 1..smile = 0.5..eyes = 0.8; ranked(s, 90, faces: 0, smile: 0, eyes: 0);
      final r = await restorePicks(LastRun([2024], {2024: [LastPick(s.a.id)]}), {s.a.id: s}, c, 'k', (x) async => x.thumb!, now: 0);
      expect(r[2024]!.single.score, closeTo(0.6 * 90 + 0.2 * 50 + 0.2 * 80, 1e-9));
    });
  });

  group('restorePicks', () {
    test('a pick whose thumbnail throws is skipped; the others come back', () async {
      final cs = shots(3); for (final s in cs) { ranked(s, 80); }
      final r = await restorePicks(LastRun([2024], {2024: [for (final s in cs) LastPick(s.a.id)]}), {for (final s in cs) s.a.id: s}, c, 'k',
          (x) async { if (x == cs[1]) throw Exception('demo: thumbnail failed'); return x.thumb!; }, now: 0);
      expect(r[2024]!.map((p) => p.s), [cs[0], cs[2]]);
    });
    test('an uploaded obj older than 13 days or without a time is dropped; a recent one is kept with its time', () async {
      final cs = shots(3); for (final s in cs) { ranked(s, 80); } const now = 100 * 86400;
      final last = LastRun([2024], {2024: [LastPick(cs[0].a.id, 'u/demo/0.jpg', now - 86400), LastPick(cs[1].a.id, 'u/demo/1.jpg', now - 14 * 86400), LastPick(cs[2].a.id, 'u/demo/2.jpg')]});
      final r = (await restorePicks(last, {for (final s in cs) s.a.id: s}, c, 'k', (x) async => x.thumb!, now: now))[2024]!;
      expect(r.map((p) => p.obj), ['u/demo/0.jpg', null, null]); expect(r.map((p) => p.at), [now - 86400, null, null]);
    });
  });

  test('peopleOff runs finish, recluster and merge in another isolate and returns the updated people', () async {
    final all = [for (int i = 0; i < 6; i++) faced(i, [i % 2])], p = peopleOf(all); p.sens = 2; p.choose({idOf(p, all[0], 0)});
    final r = await peopleOff(p, 1); expect(r, isNot(same(p))); expect(r.sens, 2); expect(r.shown().length, 2); expect(r.chosenIds().length, 1);
    final m = await peopleOff(r, 2, {for (final x in r.shown()) x.id}); expect(m.shown().length, 1); expect(m.shown().single.faces, 6);
    expect((await peopleOff(m, 0)).shown().single.chosen, isTrue);
  });

  group('one scan or ranking at a time', () {
    test('a second run while the first is going is refused and never starts', () async {
      final g = OneRun(), gate = Completer<void>(); var starts = 0;
      final first = g.run(() async { starts++; await gate.future; });
      expect(g.on, isTrue);
      expect(await g.run(() async { starts++; }), isFalse); expect(starts, 1);
      gate.complete(); expect(await first, isTrue); expect(g.on, isFalse);
      expect(await g.run(() async { starts++; }), isTrue); expect(starts, 2);
    });
    test('a run that throws frees the guard', () async {
      final g = OneRun();
      await expectLater(g.run(() async => throw StateError('demo failure')), throwsStateError);
      expect(g.on, isFalse); expect(await g.run(() async {}), isTrue);
    });
  });

  group('scan planning', () {
    bool sc(String id, {bool faces = true, Set<String> has = const {}, Set<String> tried = const {}, bool failed = false, bool retry = false}) => isScanned(id, done: {'demo-a', 'demo-b', 'demo-c'}, faces: faces, hasFaces: has.contains, tried: tried, failed: failed, retry: retry);
    test('a record whose face detection failed and may be retried is analysed again in a later session, not again in the session that tried it', () {
      expect(sc('demo-a', faces: false, retry: true), isFalse); expect(sc('demo-a', has: {'demo-a'}, retry: true), isFalse);
      expect(sc('demo-a', retry: true, tried: {'demo-a'}), isTrue); expect(sc('demo-x', retry: true, tried: {'demo-x'}), isFalse);
    });
    test('face detection: retried while it failed in fewer than kFailTries scans, then given up (counts as scanned) - planning converges', () {
      bool plan(String? err, int n, {bool tried = false}) => sc('demo-a', faces: false, tried: tried ? {'demo-a'} : const {}, failed: detGaveUp(err, n), retry: detRetry(err, n));
      expect(plan(null, 0), isTrue); expect(plan('PlatformException: demo', 1), isFalse); expect(plan('PlatformException: demo', 2), isFalse); expect(plan('PlatformException: demo', 3), isTrue);
      const e = 'PlatformException: demo'; // a device where detection always fails: each later session's scan stores one more failure, until it is given up
      ShotRec rec(ShotRec? prev) => ShotRec(m: 1, sharp: 1, expo: 1, faces: 0, hash: 1, de: e, dn: detFailCount(prev, e));
      var r = rec(null), scans = 1;
      while (!plan(r.de, r.dn) && scans < 10) { scans++; r = rec(r); }
      expect(scans, kFailTries); expect(r.dn, kFailTries);
      final rec0 = r;
      expect(detFailCount(rec0, null), 0); expect(detFailCount(const ShotRec(m: 1, sharp: 1, expo: 1, faces: 0, hash: 1), 'x'), 1);
    });
    test('a photo whose analysis failed (this session, or given up) counts as scanned, with or without faces', () {
      expect(sc('demo-x', failed: true), isTrue); expect(sc('demo-x', faces: false, failed: true), isTrue); expect(sc('demo-b', failed: true), isTrue);
      expect(sc('demo-x'), isFalse);
    });
    test('without face measuring a scan record is enough', () { expect(sc('demo-a', faces: false), isTrue); expect(sc('demo-x', faces: false), isFalse); });
    test('with face measuring a face entry is needed, or an attempt this session', () {
      expect(sc('demo-a', has: {'demo-a'}), isTrue);
      expect(sc('demo-b'), isFalse); // analysed in an earlier session without faces: analysed again
      expect(sc('demo-b', tried: {'demo-b'}), isTrue); // faces not measurable this session: not retried on every scan
      expect(sc('demo-x', tried: {'demo-x'}, has: {'demo-x'}), isFalse); // no scan record: never counts
    });
    test('needsScan: a chosen year without analysed photos', () {
      final a = [demoShot(0, 2024), demoShot(1, 2023)];
      expect(needsScan([2024, 2023], a), isFalse); expect(needsScan([2024, 2022], a), isTrue); expect(needsScan([2024], const []), isTrue); expect(needsScan(const [], const []), isFalse);
    });
  });

  test('mergeGallery keeps the known Shot objects and lists the new ones', () {
    final old = shots(3), fresh = [demoShot(9, 2024), ...shots(3).skip(1)];
    final m = mergeGallery(fresh, old);
    expect(m.all.length, 3); expect(m.all[0], same(fresh[0])); expect(m.all[1], same(old[1])); expect(m.all[2], same(old[2]));
    expect(m.added, [fresh[0]]);
  });
}
