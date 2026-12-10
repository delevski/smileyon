import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:smileyon_app/face_model.dart' show kFaceModelId;
import 'package:smileyon_app/people.dart';

// Demo data only: synthetic vectors and fictional asset ids, no real faces.
Float32List base(int i) => Float32List(128)..[i] = 1;
Float32List norm(Float32List v) { var s = 0.0; for (final x in v) { s += x * x; } final n = sqrt(s); return Float32List.fromList([for (final x in v) x / n]); }
/// k < 28 (axis 100 + k must exist).
Float32List near(Float32List u, int k) => norm(Float32List.fromList(u)..[100 + k] += 0.05);
Float32List mix(double c) => Float32List(128)..[0] = c..[1] = sqrt(1 - c * c);
FaceRec rec(Float32List v, {double q = 1, double? smile, double? eyes}) => FaceRec(b: const [0.1, 0.1, 0.4, 0.4], e: quantize(v), smile: smile, eyes: eyes, q: q);

/// Adds [n] faces near [u], one per photo '$tag$i', with quality n-i (so '${tag}0' is best). k offsets keep vectors distinct.
void addGroup(People p, String tag, Float32List u, int n, {int k = 0}) { for (var i = 0; i < n; i++) { p.add('$tag$i', [rec(near(u, k + i), q: (n - i).toDouble())]); } }

int idOf(People p, String asset) => p.peopleIn(asset).single;

void main() {
  test('quantize keeps cosine', () {
    final a = mix(0.56), b = base(0);
    expect(sim(quantize(a), quantize(b)), closeTo(0.56, 0.02));
    expect(sim(quantize(a), quantize(a)), closeTo(1, 0.001));
    expect(quantize(Float32List(128)..[0] = 1.5)[0], 127);
    expect(faceKey('demo-a', 2), 'demo-a#2');
  });

  test('three groups become three people', () {
    final p = People();
    addGroup(p, 'a', base(0), 4); addGroup(p, 'b', base(1), 4); addGroup(p, 'c', base(2), 4);
    p.finish();
    final s = p.shown();
    expect(s.length, 3);
    for (final x in s) { expect(x.faces, 4); expect(x.photos, 4); }
    expect(s.map((x) => x.cover).toSet(), {'a0#0', 'b0#0', 'c0#0'});
  });

  test('a person needs kMinFaces faces to be shown', () {
    final p = People();
    addGroup(p, 'a', base(0), 2); addGroup(p, 'b', base(1), 3);
    p.finish();
    expect(p.shown().length, 1);
    expect(p.shown().single.id, idOf(p, 'b0'));
  });

  test('sensitivity decides whether two near groups are one person', () {
    final p = People();
    addGroup(p, 'a', base(0), 4); addGroup(p, 'b', mix(0.56), 4, k: 10);
    p.sens = 0; p.recluster();
    expect(p.shown().length, 2);
    p.sens = 2; p.recluster();
    expect(p.shown().length, 1);
    expect(p.shown().single.faces, 8);
  });

  test('two faces of one person in one photo count once', () {
    final p = People();
    p.add('a0', [rec(near(base(0), 0)), rec(near(base(0), 1))]); p.add('a1', [rec(near(base(0), 2))]);
    p.finish();
    final s = p.shown().single;
    expect(s.faces, 3); expect(s.photos, 2);
    expect(p.photosOf(s.id), {'a0', 'a1'});
  });

  test('choice survives recluster', () {
    final p = People();
    addGroup(p, 'b', base(1), 4); addGroup(p, 'a', base(0), 4);
    p.finish();
    p.choose({idOf(p, 'b0')});
    p.recluster();
    expect(p.chosenIds(), {idOf(p, 'b0')});
  });

  test('merge joins two people and survives recluster and json', () {
    final p = People();
    addGroup(p, 'a', base(0), 4); addGroup(p, 'b', base(1), 3);
    p.finish();
    p.merge({idOf(p, 'a0'), idOf(p, 'b0')});
    expect(p.shown().length, 1); expect(p.shown().single.faces, 7);
    p.recluster();
    expect(p.shown().length, 1); expect(p.shown().single.faces, 7);
    final q = People.fromJson(p.toJson('m1'), 'm1');
    expect(q.shown().length, 1); expect(q.shown().single.faces, 7);
    q.recluster();
    expect(q.shown().single.faces, 7);
  });

  test('merging a chosen person keeps the result chosen', () {
    final p = People();
    addGroup(p, 'a', base(0), 3); addGroup(p, 'b', base(1), 5);
    p.finish();
    final a = idOf(p, 'a0');
    p.choose({a});
    p.merge({a, idOf(p, 'b0')});
    expect(p.chosenIds(), {idOf(p, 'a0')});
    expect(idOf(p, 'a0'), idOf(p, 'b0'));
  });

  test('hide and unhideAll', () {
    final p = People();
    addGroup(p, 'a', base(0), 4); addGroup(p, 'b', base(1), 4);
    p.finish();
    final a = idOf(p, 'a0'), b = idOf(p, 'b0');
    p.choose({a, b});
    p.hide({a});
    expect(p.shown().map((x) => x.id), [b]);
    expect(p.shown(hidden: true).map((x) => x.id), [a]);
    expect(p.shown(hidden: true).single.hidden, isTrue);
    expect(p.chosenIds(), {b});
    p.unhideAll();
    expect(p.shown().map((x) => x.id).toSet(), {a, b});
  });

  test('chosen wins over hidden after a merge', () {
    final p = People();
    addGroup(p, 'a', base(0), 4); addGroup(p, 'b', base(1), 4);
    p.finish();
    final a = idOf(p, 'a0'), b = idOf(p, 'b0');
    p.hide({b}); p.choose({a});
    p.merge({a, b});
    final s = p.shown().single;
    expect(s.chosen, isTrue); expect(s.hidden, isFalse);
    expect(p.shown(hidden: true), isEmpty);
  });

  test('incremental add joins an existing person and keeps its id', () {
    final p = People();
    addGroup(p, 'a', base(0), 3); addGroup(p, 'b', base(1), 3);
    p.finish();
    final a = idOf(p, 'a0');
    addGroup(p, 'n', base(0), 2, k: 20);
    expect(idOf(p, 'n0'), a); expect(idOf(p, 'n1'), a); expect(idOf(p, 'a0'), a);
    p.finish();
    expect(idOf(p, 'a0'), a);
    expect(p.shown().firstWhere((x) => x.id == a).faces, 5);
  });

  test('an empty entry still counts as analysed', () {
    final p = People();
    expect(p.has('x'), isFalse);
    p.add('x', []);
    expect(p.has('x'), isTrue); expect(p.peopleIn('x'), isEmpty); expect(p.chosenFacesIn('x'), isEmpty);
  });

  test('prune drops faces and choices that lost all kept keys', () {
    final p = People();
    addGroup(p, 'a', base(0), 4); addGroup(p, 'b', base(1), 4);
    p.finish();
    final a = idOf(p, 'a0'), b = idOf(p, 'b0');
    p.choose({a, b});
    p.prune({'a3', 'b2', 'b3'});
    expect(p.has('a0'), isFalse); expect(p.has('a3'), isTrue);
    expect(p.photosOf(a), {'a3'}); expect(p.photosOf(b), {'b2', 'b3'});
    expect(p.chosenIds(), isEmpty); // b keeps a chosen key (b2#0) but has 2 faces, below kMinFaces
    expect(p.toJson('m1')['chosen'], ['b2#0']);
  });

  test('chosenFacesIn and photosOf', () {
    final p = People();
    addGroup(p, 'a', base(0), 3); addGroup(p, 'b', base(1), 3);
    p.add('both', [rec(near(base(0), 20), smile: 0.9), rec(near(base(1), 21), smile: 0.1)]);
    p.finish();
    final a = idOf(p, 'a0'), b = idOf(p, 'b0');
    p.choose({b});
    expect(p.peopleIn('both'), {a, b});
    expect(p.chosenFacesIn('both').map((f) => f.smile), [0.1]);
    expect(p.chosenFacesIn('a0'), isEmpty);
    expect(p.photosOf(a), {'a0', 'a1', 'a2', 'both'});
  });

  test('faces saved during a scan (before finish) load back and finish into the same people', () {
    // Every asset holds one face: the people are compared as a partition of the assets.
    Set<Set<String>> parts(People p, List<String> assets) { final m = <int, Set<String>>{}; for (final a in assets) { m.putIfAbsent(p.peopleIn(a).single, () => {}).add(a); } return m.values.toSet(); }
    final p = People()..sens = 2;
    addGroup(p, 'a', base(0), 4); addGroup(p, 'b', mix(0.62), 4, k: 10); addGroup(p, 'c', base(2), 3, k: 20); addGroup(p, 'd', base(3), 2, k: 23);
    final assets = [for (final t in ['a', 'b', 'c']) for (var i = 0; i < 4; i++) if (t != 'c' || i < 3) '$t$i', 'd0', 'd1'];
    final q = People.fromJson(jsonDecode(jsonEncode(p.toJson('m1'))) as Map, 'm1'); // as written mid-scan: no finish yet
    p.finish(); q.finish();
    expect(parts(q, assets), parts(p, assets));
    expect(q.shown().map((x) => (x.faces, x.photos)).toList(), p.shown().map((x) => (x.faces, x.photos)).toList());
  });

  test('a chosen person below kMinFaces is not in chosenIds; its keys stay and count again when it grows back', () {
    final p = People();
    addGroup(p, 'a', base(0), 3); addGroup(p, 'b', base(1), 3);
    p.finish();
    p.choose({idOf(p, 'a0'), idOf(p, 'b0')});
    expect(p.chosenIds(), {idOf(p, 'a0'), idOf(p, 'b0')});
    p.prune({'a0', 'a1', 'a2', 'b0', 'b1'}); // b2 left the gallery: b has 2 faces, is not shown, so it is not chosen either
    expect(p.shown().map((x) => x.id), [idOf(p, 'a0')]);
    expect(p.chosenIds(), {idOf(p, 'a0')});
    expect(p.toJson('m1')['chosen'], containsAll(['b0#0', 'b1#0']));
    p.add('b9', [rec(near(base(1), 9))]); p.finish();
    expect(p.chosenIds(), {idOf(p, 'a0'), idOf(p, 'b0')});
  });

  test('json round trip keeps everything; another model keeps only settings', () {
    final p = People()..sens = 2..on = true;
    addGroup(p, 'a', base(0), 4); addGroup(p, 'b', base(1), 4);
    p.add('x', []);
    p.finish();
    p.choose({idOf(p, 'a0')}); p.hide({idOf(p, 'b0')});
    final j = p.toJson('m1');
    final q = People.fromJson(j, 'm1');
    expect(q.sens, 2); expect(q.on, isTrue); expect(q.has('x'), isTrue);
    expect(q.chosenIds(), {idOf(q, 'a0')});
    expect(q.shown().map((x) => x.id), [idOf(q, 'a0')]);
    expect(q.shown(hidden: true).map((x) => x.id), [idOf(q, 'b0')]);
    expect(q.chosenFacesIn('a1').single.e, p.chosenFacesIn('a1').single.e);
    final o = People.fromJson(j, 'other-model');
    expect(o.has('a0'), isFalse); expect(o.has('x'), isFalse); expect(o.chosenIds(), isEmpty); expect(o.shown(), isEmpty);
    expect(o.sens, 2); expect(o.on, isTrue);
  });

  test('re-adding a photo keeps chosen, hidden and merge keys', () {
    final p = People();
    addGroup(p, 'a', base(0), 4); addGroup(p, 'b', base(1), 4); addGroup(p, 'c', base(2), 3); addGroup(p, 'd', base(3), 3, k: 5);
    p.finish();
    p.choose({idOf(p, 'a0')}); p.hide({idOf(p, 'b0')}); p.merge({idOf(p, 'c0'), idOf(p, 'd0')});
    // Same analysis again (as after an edited photo or a scan-cache version bump).
    for (final t in ['a', 'b', 'c']) { p.add('${t}0', [rec(near(t == 'a' ? base(0) : t == 'b' ? base(1) : base(2), 0), q: t == 'a' ? 4 : t == 'b' ? 4 : 3)]); }
    p.add('d0', [rec(near(base(3), 5), q: 3)]);
    final j = p.toJson('m1');
    expect((j['chosen'] as List), contains('a0#0')); expect((j['hidden'] as List), contains('b0#0')); expect((j['merges'] as List).length, 1);
    expect(p.chosenIds(), {idOf(p, 'a0')});
    expect(p.shown(hidden: true).map((x) => x.id), [idOf(p, 'b0')]);
    p.recluster();
    expect(p.chosenIds(), {idOf(p, 'a0')});
    expect(p.shown(hidden: true).map((x) => x.id), [idOf(p, 'b0')]);
    expect(idOf(p, 'c0'), idOf(p, 'd0'));
    expect(p.shown().firstWhere((x) => x.id == idOf(p, 'c0')).faces, 6);
  });

  test('re-adding a photo with fewer faces updates faces, photos and photosOf', () {
    final p = People();
    addGroup(p, 'a', base(0), 3);
    p.add('m', [rec(near(base(0), 10), q: 10), rec(near(base(0), 11), q: 9)]);
    p.finish();
    final a = idOf(p, 'a0');
    p.choose({a}); // kept keys: m#0, m#1, a0#0
    expect(p.shown().single.faces, 5); expect(p.shown().single.photos, 4);
    p.add('m', [rec(near(base(0), 10), q: 10)]); // m#1 now points past the end
    expect(p.shown().single.faces, 4); expect(p.shown().single.photos, 4); expect(p.photosOf(a), {'a0', 'a1', 'a2', 'm'});
    expect(p.chosenIds(), {a}); expect(p.chosenFacesIn('m').single.q, 10);
    p.add('m', []);
    expect(p.has('m'), isTrue); expect(p.peopleIn('m'), isEmpty);
    expect(p.shown().single.faces, 3); expect(p.shown().single.photos, 3); expect(p.photosOf(a), {'a0', 'a1', 'a2'});
    expect(p.chosenIds(), {a}); // a0#0 still holds the choice
    expect(p.shown().single.cover, 'a0#0');
    p.add('m', [rec(near(base(1), 12))]);
    expect(p.peopleIn('m').single, isNot(a)); expect(p.photosOf(a), {'a0', 'a1', 'a2'});
  });

  test('non-finite numbers are cleaned so saving works', () {
    final p = People();
    p.add('n', [FaceRec(b: [double.nan, 0.1, double.infinity, 0.4], e: quantize(base(0)), smile: double.infinity, eyes: double.nan, q: double.nan)]);
    expect(p.peopleIn('n').length, 1);
    final j = jsonDecode(jsonEncode(p.toJson('m1'))) as Map;
    final m = (j['faces']['n'] as List).single as Map;
    expect(m['b'], [0, 0.1, 0, 0.4]); expect(m['sm'], isNull); expect(m['ey'], isNull); expect(m['q'], 0);
    expect(People.fromJson(j, 'm1').has('n'), isTrue);
  });

  test('a face with a wrong embedding size is skipped in add and in fromJson', () {
    final p = People();
    p.add('x', [rec(near(base(1), 5)), FaceRec(b: const [0, 0, 1, 1], e: Int8List(64), q: 50), rec(near(base(0), 6), q: 9)]);
    addGroup(p, 'a', base(0), 3);
    p.finish();
    expect(p.peopleIn('x').length, 2);
    final a = idOf(p, 'a0');
    p.choose({a}); // x#1 (the third input face, second kept) is the best face of a
    expect(p.toJson('m1')['chosen'], contains('x#1'));
    expect(p.chosenFacesIn('x').single.q, 9);
    // A file where x's first face is broken: only that face goes; x#1 becomes x#0.
    final j = jsonDecode(jsonEncode(p.toJson('m1'))) as Map;
    (j['faces']['x'] as List)[0]['e'] = base64Encode(Uint8List(64));
    final q = People.fromJson(j, 'm1');
    expect(q.has('x'), isTrue); expect(q.has('a0'), isTrue);
    expect(q.chosenFacesIn('x').single.q, 9);
    expect(q.toJson('m1')['chosen'], contains('x#0'));
    expect(q.shown().single.faces, 4); expect(q.chosenIds(), {q.shown().single.id});
  });

  test('merge pairs are stored once', () {
    final p = People();
    addGroup(p, 'a', base(0), 4); addGroup(p, 'b', base(1), 3);
    p.finish();
    p.merge({idOf(p, 'a0'), idOf(p, 'b0')});
    final j = jsonDecode(jsonEncode(p.toJson('m1'))) as Map;
    final pair = (j['merges'] as List).single as List;
    j['merges'] = [pair, pair, [pair[1], pair[0]]];
    final q = People.fromJson(j, 'm1');
    expect((q.toJson('m1')['merges'] as List).length, 1);
    q.sens = 0; q.recluster(); q.sens = 1; q.recluster();
    expect(q.shown().single.faces, 7);
    q.merge({q.shown().single.id});
    expect((q.toJson('m1')['merges'] as List).length, 1);
  });

  group('FaceStore', () {
    late Directory dir; late String path;
    setUp(() { dir = Directory.systemTemp.createTempSync(); path = '${dir.path}/faces.json'; });
    tearDown(() { dir.deleteSync(recursive: true); });

    test('round trip', () async {
      final s = FaceStore(path);
      s.people.on = true; addGroup(s.people, 'a', base(0), 3); s.people.finish(); s.people.choose({idOf(s.people, 'a0')});
      await s.save('m1');
      expect(File('$path.tmp').existsSync(), isFalse);
      final t = FaceStore(path); await t.load('m1');
      expect(t.people.on, isTrue); expect(t.people.shown().single.faces, 3); expect(t.people.chosenIds(), {idOf(t.people, 'a0')});
    });

    test('bad or missing files load empty', () async {
      for (final c in ['{', '[]', '{"v":9}', null]) {
        final f = File(path);
        if (c == null) { if (f.existsSync()) f.deleteSync(); } else { f.writeAsStringSync(c); }
        final s = FaceStore(path); await s.load('m1');
        expect(s.people.has('a0'), isFalse, reason: '$c'); expect(s.people.shown(), isEmpty); expect(s.people.on, isFalse);
      }
    });

    test('overlapping saves leave the latest data', () async {
      final s = FaceStore(path);
      addGroup(s.people, 'a', base(0), 3);
      final f1 = s.save('m1');
      s.people.add('late', [rec(near(base(0), 10))]);
      final f2 = s.save('m1');
      s.people.add('later', [rec(near(base(1), 11))]); s.people.on = true; // after both calls: only a save that reads the data at its turn writes this
      await Future.wait([f1, f2]);
      expect(File('$path.tmp').existsSync(), isFalse);
      final t = FaceStore(path); await t.load('m1');
      expect(t.people.has('a2'), isTrue); expect(t.people.has('late'), isTrue); expect(t.people.has('later'), isTrue); expect(t.people.on, isTrue);
    });

    test('a faces.json of 0.11.0 (nose-based alignment) loads empty with its toggle and sensitivity; re-measured faces of the same photos then group without error', () async {
      const old = 'qc-mobilefacenet-0.68.0-float'; expect(kFaceModelId, isNot(old));
      final s = FaceStore(path); s.people..on = true..sens = 0; addGroup(s.people, 'a', base(0), 4); addGroup(s.people, 'b', base(1), 3); s.people.finish();
      s.people.choose({idOf(s.people, 'a0')}); s.people.hide({idOf(s.people, 'b0')}); s.people.merge({idOf(s.people, 'a0'), idOf(s.people, 'b0')}); await s.save(old);
      final t = FaceStore(path); await t.load(kFaceModelId);
      expect(t.people.on, isTrue); expect(t.people.sens, 0); expect(t.people.has('a0'), isFalse, reason: 'so the planner measures the photo again'); expect(t.people.shown(), isEmpty); expect(t.people.chosenIds(), isEmpty);
      addGroup(t.people, 'a', base(0), 4); t.people.finish(); expect(t.people.shown().single.chosen, isFalse, reason: 'old choices are not carried over'); await t.save(kFaceModelId);
      final u = FaceStore(path); await u.load(kFaceModelId); expect(u.people.shown().single.faces, 4);
    });

    test('clear deletes the file', () async {
      final s = FaceStore(path);
      addGroup(s.people, 'a', base(0), 3);
      await s.save('m1');
      expect(File(path).existsSync(), isTrue);
      await s.clear();
      expect(File(path).existsSync(), isFalse); expect(s.people.has('a0'), isFalse);
    });
  });
}
