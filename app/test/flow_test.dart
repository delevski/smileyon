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
}
