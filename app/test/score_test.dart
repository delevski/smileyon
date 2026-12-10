import 'package:flutter_test/flutter_test.dart';
import 'package:smileyon_app/score.dart';

void main() {
  test('prominent ignores small background faces', () {
    final r = prominent([(area: 100.0, smile: 0.9, eyes: 0.8), (area: 50.0, smile: 0.5, eyes: 0.2), (area: 30.0, smile: 0.0, eyes: 0.0)]);
    expect(r.smile, closeTo(0.7, 1e-9)); expect(r.eyes, closeTo(0.2, 1e-9));
  });
  test('prominent keeps unknown as null', () {
    expect(prominent([]).eyes, isNull);
    final r = prominent([(area: 10.0, smile: null, eyes: null)]); expect(r.smile, isNull); expect(r.eyes, isNull);
    expect(prominent([(area: 10.0, smile: null, eyes: 0.6), (area: 9.0, smile: 0.4, eyes: null)]).smile, closeTo(0.4, 1e-9));
  });
  test('techScore', () {
    expect(techScore(sharp: 80, expo: 70, faces: 2, smile: 0.8, eyes: 0.9, big: true), closeTo(84.5, 1e-9));
    expect(techScore(sharp: 80, expo: 70, faces: 0, big: false), closeTo(42, 1e-9));
    expect(techScore(sharp: 80, expo: 70, faces: 1, big: false), closeTo(66, 1e-9));
    expect(techScore(sharp: 100, expo: 100, faces: 5, smile: 1, eyes: 1, big: true), 100);
  });
  test('isBlink', () {
    expect(isBlink(1, 0.34), isTrue); expect(isBlink(1, 0.35), isFalse); expect(isBlink(0, 0.1), isFalse); expect(isBlink(2, null), isFalse);
  });
  test('finalScore', () {
    expect(finalScore(agentScore: 90, agentSmile: 0, agentEyes: 0, hasFaces: false), 90);
    expect(finalScore(agentScore: 90, agentSmile: 80, agentEyes: 100, hasFaces: true), closeTo(90, 1e-9));
    expect(finalScore(agentScore: 80, agentSmile: 50, agentEyes: 20, hasFaces: true), closeTo(62, 1e-9));
    expect(finalScore(agentScore: 80, agentSmile: 50, devEyes: 0.9, hasFaces: true), closeTo(76, 1e-9));
    expect(finalScore(agentScore: 80, agentSmile: 50, hasFaces: true), closeTo(74, 1e-9));
    expect(finalScore(agentScore: 90, agentSmile: 80, agentEyes: 100, hasFaces: true, match: 60), closeTo(75, 1e-9));
  });
  test('orderCandidates puts blinks last but never empties a year', () {
    expect(orderCandidates<int>([1, 2, 3, 4, 5], (x) => x.isEven, 4), [1, 3, 5, 2]);
    expect(orderCandidates<int>([2, 4, 6], (x) => true, 2), [2, 4]);
  });
  test('dropAgentBlinks keeps at least keep items', () {
    expect(dropAgentBlinks<int>([9, 8, 7, 6, 5], (x) => x == 8 || x == 6, 3), [9, 7, 5]);
    expect(dropAgentBlinks<int>([9, 8, 7, 6], (x) => x == 8 || x == 6, 3), [9, 8, 7]);
    expect(dropAgentBlinks<int>([9, 8], (x) => true, 3), [9, 8]);
  });
  test('roundRobin takes one from each list in turn', () {
    expect(roundRobin<int>([[1, 2, 3], [4], [5, 6]], 5), [1, 4, 5, 2, 6]);
    expect(roundRobin<int>([[1, 2], [1, 3]], 4), [1, 3, 2]);
    expect(roundRobin<int>([], 3), isEmpty);
    expect(roundRobin<int>([[1, 2, 3], [4, 5]], 3), [1, 4, 2]);
  });
  test('roundRobin skips equal items, not only identical ones', () {
    final ab = String.fromCharCodes([97, 98]);
    expect(identical(ab, 'ab'), isFalse);
    expect(roundRobin<String>([['ab', 'c'], [ab, 'd']], 4), ['ab', 'd', 'c']);
    final x = Object(), y = Object();
    expect(roundRobin<Object>([[x, y], [x]], 3), [x, y]);
  });
}
