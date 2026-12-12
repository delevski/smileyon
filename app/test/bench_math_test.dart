import 'package:flutter_test/flutter_test.dart';
import 'package:smileyon_app/bench_math.dart';

BFace f(List<double> b) => (b: b, wPx: 100, el: true, smile: null, eyes: null);
BPhoto p({List<BFace> faces = const [], String? err, int sharp = 10, int expo = 10, int hash = 0, int tSec = 0}) => (ms: 1, w: 100, h: 100, quick: false, err: err, faces: faces, sharp: sharp, expo: expo, hash: hash, tSec: tSec);
List<({String id, DateTime date})> mk(int years, int per) => [for (var y = 0; y < years; y++) for (var i = 0; i < per; i++) (id: 'y$y-${i.toString().padLeft(4, '0')}', date: DateTime(2015 + y, 1, 1).add(Duration(hours: i)))];

void main() {
  test('iou', () { expect(iou([0,0,.5,.5],[0,0,.5,.5]), 1); expect(iou([0,0,.5,.5],[.5,.5,1,1]), 0); expect(iou([0,0,.4,.4],[.2,0,.6,.4]), closeTo(1/3, 1e-9)); });
  test('pickSample: 200 ids, 8 blocks of 25 consecutive, deterministic', () {
    final all = mk(10, 100).reversed.toList(); final a = pickSample(all)!;
    expect(a.length, 200); expect(a.toSet().length, 200); expect(pickSample(all), a);
    for (var k = 0; k < 8; k++) { final blk = a.sublist(k * 25, k * 25 + 25); final y = blk.first.split('-')[0]; final idx = [for (final s in blk) int.parse(s.split('-')[1])]; expect(blk.every((s) => s.startsWith('$y-')), true); for (var i = 1; i < 25; i++) { expect(idx[i], idx[i - 1] + 1); } }
    expect({for (var k = 0; k < 8; k++) a[k * 25].split('-')[0]}.length, 8);
  });
  test('pickSample: under 200 photos gives null', () { expect(pickSample(mk(1, 199)), isNull); expect(pickSample(mk(2, 99)), isNull); });
  test('pickSample: 3 years share 8 runs without overlap', () {
    final a = pickSample(mk(3, 300))!; expect(a.length, 200); expect(a.toSet().length, 200);
    final per = <String, int>{}; for (final s in a) { per[s.split('-')[0]] = (per[s.split('-')[0]] ?? 0) + 1; }
    expect(per, {'y0': 75, 'y1': 75, 'y2': 50}); // k%3: years get 3,3,2 runs
  });
  test('pickSample: two runs in one year that would overlap are pushed back, null when not fitting', () {
    final a = pickSample(mk(1, 200), runs: 2, len: 100)!; expect(a.length, 200);
    expect(pickSample(mk(1, 199), runs: 2, len: 100), isNull);
  });
  test('pickSample: 7 years, 8 runs: the extra run goes to the biggest year, small years keep one run', () {
    final sizes = [30, 400, 60, 500, 45, 300, 200];
    final all = [for (var y = 0; y < sizes.length; y++) for (var i = 0; i < sizes[y]; i++) (id: 'y$y-${i.toString().padLeft(4, '0')}', date: DateTime(2015 + y, 1, 1).add(Duration(hours: i)))];
    final a = pickSample(all)!; expect(a.length, 200); expect(a.toSet().length, 200);
    final per = <String, int>{}; for (final s in a) { per[s.split('-')[0]] = (per[s.split('-')[0]] ?? 0) + 1; }
    expect(per['y3'], 50); expect(per['y0'], 25); expect(per['y4'], 25);
  });
  test('pickSample: years of 25 and 175 photos get 1 and 7 runs', () {
    final all = [for (var i = 0; i < 25; i++) (id: 'y0-${i.toString().padLeft(4, '0')}', date: DateTime(2015, 1, 1).add(Duration(hours: i))), for (var i = 0; i < 175; i++) (id: 'y1-${i.toString().padLeft(4, '0')}', date: DateTime(2016, 1, 1).add(Duration(hours: i)))];
    final a = pickSample(all)!; expect(a.length, 200); expect(a.toSet().length, 200); expect(a.where((s) => s.startsWith('y0-')).length, 25);
  });
  test('pickSample: with at least as many years as runs, run k goes to year k*Y~/runs', () {
    final a = pickSample(mk(16, 100))!; expect(a.length, 200);
    expect([for (var k = 0; k < 8; k++) a[k * 25].split('-')[0]], [for (var k = 0; k < 8; k++) 'y${k * 2}']);
  });
  test('pickSample: not enough capacity gives null', () {
    final all = [for (var i = 0; i < 30; i++) (id: 'y0-${i.toString().padLeft(4, '0')}', date: DateTime(2015, 1, 1).add(Duration(hours: i))), for (var i = 0; i < 160; i++) (id: 'y1-${i.toString().padLeft(4, '0')}', date: DateTime(2016, 1, 1).add(Duration(hours: i))), for (var i = 0; i < 10; i++) (id: 'y2-$i', date: DateTime(2017, 1, 1).add(Duration(hours: i)))];
    expect(pickSample(all), isNull);
  });
  test('unionFaces: the best overlap wins, and two faces of one run never share a union face', () {
    final u = unionFaces([p(faces: [f([0,0,.4,.4])]), p(faces: [f([.1,0,.5,.4]), f([0,0,.4,.4])])]);
    expect(u.boxes.length, 2); expect(u.found[0], [0, 1]); expect(u.found[1], [-1, 0]);
    final v = unionFaces([p(faces: [f([0,0,.4,.4]), f([.01,0,.41,.4])])]); expect(v.boxes.length, 2);
  });
  test('unionFaces: same face in two runs is one union face, a face only one run found is disputed', () {
    final u = unionFaces([p(faces: [f([.1,.1,.3,.3]), f([.6,.6,.8,.8])]), p(faces: [f([.11,.1,.31,.3])])]);
    expect(u.boxes.length, 2); expect(u.boxes[0], [.1,.1,.3,.3]); expect(u.found[0], [0, 0]); expect(u.found[1], [1, -1]);
    expect(disputed(u.found[0]), false); expect(disputed(u.found[1]), true);
  });
  test('unionFaces: a run with an error is null in the row and never makes a face disputed by itself', () {
    final u = unionFaces([p(faces: [f([.1,.1,.3,.3])]), p(err: 'boom'), p(faces: [f([.1,.1,.3,.3])])]);
    expect(u.found[0], [0, null, 0]); expect(disputed(u.found[0]), false);
    expect(disputed([0, null, -1]), true); expect(disputed([-1, null]), false); expect(disputed([null, null]), false);
  });
  test('dupKeepers: of three near-identical photos within 3 hours the sharpest keeps, a photo 4 hours later is its own keeper', () {
    final k = dupKeepers([p(sharp: 5, hash: 0xFF, tSec: 0), p(sharp: 9, hash: 0xFF, tSec: 3600), p(sharp: 7, hash: 0xFE, tSec: 7200), p(sharp: 20, hash: 0xFF, tSec: 7200 + 4 * 3600)]);
    expect(k, [1, 1, 1, 3]);
    expect(dupKeepers([p(hash: 0), p(hash: 0x3F, tSec: 60)]), [0, 1]); // distance 6
  });
  test('dupKeepers: exactly 3 hours apart is not a duplicate; a chain is one group', () {
    expect(dupKeepers([p(tSec: 0), p(tSec: 10800)]), [0, 1]);
    final k = dupKeepers([p(sharp: 1, hash: 0, tSec: 0), p(sharp: 9, hash: 0x1F, tSec: 60), p(sharp: 2, hash: 0x3FF, tSec: 120)]); expect(k, [1, 1, 1]);
  });
  test('iou: inverted and zero-area boxes give 0', () { expect(iou([.5,.5,.1,.1],[.2,.2,.4,.4]), 0); expect(iou([.2,.2,.2,.2],[.2,.2,.2,.2]), 0); });
  test('pairChange: identical grouping 0; one face moved to another person changes exactly the pairs it is in', () {
    expect(pairChange([1,1,2],[1,1,2]), 0); expect(pairChange([1,1,2],[1,2,2]), closeTo(2/3, 1e-9));
    expect(() => pairChange([1,1],[1]), throwsArgumentError);
    expect(pairChange([1],[2]), 0); expect(pairChange([-1,-1],[-1,-1]), 0); expect(pairChange([-1,-1],[3,3]), 1);
  });
}
