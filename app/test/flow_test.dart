import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:smileyon_app/analyzer.dart';
import 'package:smileyon_app/cache.dart';
import 'package:smileyon_app/main.dart';
import 'demo.dart';

// Demo data only: fictional shots (demoShot), ids and captions.
void main() {
  late Directory dir; late ScanCache c;
  setUp(() { dir = Directory.systemTemp.createTempSync(); c = ScanCache('${dir.path}/scan_cache.json'); });
  tearDown(() { dir.deleteSync(recursive: true); });

  List<Shot> shots(int n) => [for (var i = 0; i < n; i++) demoShot(i, 2024)..tech = i.toDouble()];
  void ranked(Shot s, int score, {int? smile = 80, int? eyes = 90, int faces = 1, Map<String, int>? match}) =>
      c.putRank(s.a.id, RankRec(p: 'k', score: score, faces: faces, smile: smile, eyes: eyes, caption: 'כיתוב הדגמה', match: match));
  List<Pick> picks(List<Shot> cands, {String? person, required int keep}) => buildPicks(cands, [for (final s in cands) s.thumb!], c, 'k', person: person, keep: keep);

  group('rankCandidates', () {
    test('blinks go last, 23 at most', () {
      final all = shots(30); for (final s in all.where((s) => s.tech >= 25)) { s.eyes = 0.1; }
      final r = rankCandidates(all, person: false);
      expect(r.length, 23);
      expect(r.where((s) => s.tech >= 25), isEmpty);
      expect(r.first.tech, 24);
    });
    test('a year of blinks still has candidates', () {
      final all = shots(4); for (final s in all) { s.eyes = 0.1; }
      expect(rankCandidates(all, person: false).length, 4);
    });
    test('person: only photos with faces when at least 3 exist', () {
      final all = shots(10); for (final s in all.skip(5)) { s.faces = 0; s.smile = null; s.eyes = null; }
      final r = rankCandidates(all, person: true);
      expect(r.map((s) => s.a.id).toSet(), all.take(5).map((s) => s.a.id).toSet());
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
    test('person: low match dropped, match weighs half', () {
      final cs = shots(2); ranked(cs[0], 95, match: {'p1': 30}); ranked(cs[1], 90, match: {'p1': 60});
      final p = picks(cs, person: 'p1', keep: 5);
      expect(p.map((x) => x.s), [cs[1]]);
      expect(p.first.score, closeTo(74, 1e-9)); // 0.5*88 + 0.5*60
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
      final r = await restorePicks(LastRun([2024], null, {2024: [LastPick(s.a.id)]}), {s.a.id: s}, c, 'k', (x) async => x.thumb!, now: 0);
      expect(r[2024]!.single.score, closeTo(0.6 * 90 + 0.2 * 50 + 0.2 * 80, 1e-9));
    });
  });

  group('restorePicks', () {
    test('a pick whose thumbnail throws is skipped; the others come back', () async {
      final cs = shots(3); for (final s in cs) { ranked(s, 80); }
      final r = await restorePicks(LastRun([2024], null, {2024: [for (final s in cs) LastPick(s.a.id)]}), {for (final s in cs) s.a.id: s}, c, 'k',
          (x) async { if (x == cs[1]) throw Exception('demo: thumbnail failed'); return x.thumb!; }, now: 0);
      expect(r[2024]!.map((p) => p.s), [cs[0], cs[2]]);
    });
    test('an uploaded obj older than 13 days or without a time is dropped; a recent one is kept with its time', () async {
      final cs = shots(3); for (final s in cs) { ranked(s, 80); } const now = 100 * 86400;
      final last = LastRun([2024], null, {2024: [LastPick(cs[0].a.id, 'u/demo/0.jpg', now - 86400), LastPick(cs[1].a.id, 'u/demo/1.jpg', now - 14 * 86400), LastPick(cs[2].a.id, 'u/demo/2.jpg')]});
      final r = (await restorePicks(last, {for (final s in cs) s.a.id: s}, c, 'k', (x) async => x.thumb!, now: now))[2024]!;
      expect(r.map((p) => p.obj), ['u/demo/0.jpg', null, null]); expect(r.map((p) => p.at), [now - 86400, null, null]);
    });
  });

  test('mergeGallery keeps the known Shot objects and lists the new ones', () {
    final old = shots(3), fresh = [demoShot(9, 2024), ...shots(3).skip(1)];
    final m = mergeGallery(fresh, old);
    expect(m.all.length, 3); expect(m.all[0], same(fresh[0])); expect(m.all[1], same(old[1])); expect(m.all[2], same(old[2]));
    expect(m.added, [fresh[0]]);
  });
}
