import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smileyon_app/api.dart';
import 'package:smileyon_app/cache.dart';
import 'package:smileyon_app/main.dart';
import 'demo.dart';

// Demo data only: fictional photos from demoShot, fictional object names.

/// The real AppState and its real upload loop; one photo's upload is scripted ([uploadOne]). The cache lives in a temp directory of its own.
class UpState extends AppState {
  UpState(ScanCache c) { ready = true; cache = c; token = 'demo-token'; stage = Stage.results; }
  final List<String> calls = []; final Set<String> failing = {}; Future<void> Function(String id)? during;
  @override Future<String?> uploadOne(Pick p, String token) async {
    final id = p.s.a.id; calls.add(id); final d = during; if (d != null) await d(id);
    return failing.contains(id) ? null : 'u/demo/$id.jpg';
  }
}

final List<Directory> _dirs = [];
String _tmp() { final d = Directory.systemTemp.createTempSync('smy_up_'); _dirs.add(d); return d.path; }
/// A cache whose save throws while [boom] is set.
class _Boom extends ScanCache { _Boom(super.path); bool boom = false; @override Future<void> save() async { if (boom) throw const FileSystemException('demo'); return super.save(); } }

/// A state with [n] demo picks of 2024 on screen and in the saved last run; the first [done] already have an object name.
Future<UpState> _st({int n = 3, int done = 0, ScanCache? c}) async {
  final cc = c ?? ScanCache('${_tmp()}/scan_cache.json'), st = UpState(cc);
  st.results[2024] = [for (int i = 0; i < n; i++) Pick(demoShot(i, 2024), RankRow(i, 80, 0, 0, null, null, '', '', ''), Uint8List(0), 80.0)];
  for (int i = 0; i < done; i++) { st.results[2024]![i]..obj = 'u/demo/old-$i.jpg'..at = nowSec(); }
  cc.last = LastRun([2024], {2024: [for (final p in st.results[2024]!) LastPick(p.s.a.id, p.obj, p.at)]});
  await cc.save(); return st;
}
/// The object names of the saved last run as the cache file holds them, after every write queued so far.
Future<List<String?>> onDisk(UpState st, String path) async { try { await st.cache!.pending; } catch (_) {} final c = ScanCache(path); await c.load(); return [for (final l in c.last?.picks[2024] ?? const <LastPick>[]) l.obj]; }
String _path(UpState st) => st.cache!.path;
String _id(int i) => demoShot(i, 2024).a.id;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDownAll(() { for (final d in _dirs) { try { d.deleteSync(recursive: true); } catch (_) {} } });

  test('each uploaded photo is saved before the next one starts', () async {
    final st = await _st(); List<String?>? atSecond;
    st.during = (id) async { if (id == _id(1)) atSecond = await onDisk(st, _path(st)); };
    await st.uploadPicks();
    expect(atSecond, ['u/demo/${_id(0)}.jpg', null, null]);
    expect(await onDisk(st, _path(st)), [for (int i = 0; i < 3; i++) 'u/demo/${_id(i)}.jpg']);
    expect(st.upOk, 3); expect(st.busy, isFalse);
  });

  test('a pick that already has an object name is not uploaded again', () async {
    final st = await _st(done: 1); await st.uploadPicks();
    expect(st.calls, [_id(1), _id(2)]); expect((await onDisk(st, _path(st))).first, 'u/demo/old-0.jpg'); expect(st.upOk, 3);
  });

  test('a failed photo is counted and stays without an object name', () async {
    final st = await _st(); st.failing.add(_id(1)); await st.uploadPicks();
    expect(await onDisk(st, _path(st)), ['u/demo/${_id(0)}.jpg', null, 'u/demo/${_id(2)}.jpg']); expect(st.upOk, 2); expect(st.upMsg, contains('1 נכשלו'));
  });

  test('a failing cache save does not stop the upload; busy is released', () async {
    final c = _Boom('${_tmp()}/scan_cache.json'), st = await _st(c: c); c.boom = true;
    await st.uploadPicks();
    expect(st.calls.length, 3); expect(st.busy, isFalse); expect(st.upOk, 3);
  });

  test('a second uploadPicks while one runs returns at once', () async {
    final st = await _st(); final gate = Completer<void>(); st.during = (id) => id == _id(0) ? gate.future : Future<void>.value();
    final a = st.uploadPicks(); await Future<void>.delayed(const Duration(milliseconds: 20));
    final b = st.uploadPicks(); await b; expect(st.calls, [_id(0)], reason: 'the second call started nothing');
    gate.complete(); await a; expect(st.calls.length, 3);
  });

  group('continuing by itself', () {
    Future<bool?> flag(String k) async => (await SharedPreferences.getInstance()).getBool(k);

    test('upRun is set while uploading and removed at the end', () async {
      final st = await _st(); bool? mid; st.during = (id) async { mid ??= await flag('upRun'); };
      await st.uploadPicks(); expect(mid, isTrue); expect(await flag('upRun'), isNull);
    });

    test('with upRun, a token and a restored pick without an object name the upload continues by itself and skips saved ones', () async {
      SharedPreferences.setMockInitialValues({'upRun': true}); final st = await _st(done: 1);
      expect(await st.resumeUpload(), isTrue); expect(st.calls, [_id(1), _id(2)]); expect(await flag('upRun'), isNull); expect(st.upOk, 3);
    });

    test('upRun with nothing to continue clears the flag and uploads nothing', () async {
      SharedPreferences.setMockInitialValues({'upRun': true}); final noToken = await _st()..token = null;
      expect(await noToken.resumeUpload(), isFalse); expect(noToken.calls, isEmpty); expect(await flag('upRun'), isNull);
      SharedPreferences.setMockInitialValues({'upRun': true}); final noPicks = await _st()..results.clear(); // nothing restored: no last run, or its photos are gone from the gallery
      expect(await noPicks.resumeUpload(), isFalse); expect(noPicks.calls, isEmpty); expect(await flag('upRun'), isNull);
      SharedPreferences.setMockInitialValues({'upRun': true}); final allUp = await _st(done: 3);
      expect(await allUp.resumeUpload(), isFalse); expect(allUp.calls, isEmpty); expect(await flag('upRun'), isNull);
    });

    test('upRun and upPending together run one upload', () async {
      SharedPreferences.setMockInitialValues({'upRun': true, 'upPending': true}); final st = await _st();
      expect(await st.resumeUpload(), isTrue); expect(st.calls.length, 3); expect(await flag('upRun'), isNull); expect(await flag('upPending'), isNull);
      expect(await st.resumeUpload(), isFalse); expect(st.calls.length, 3);
    });

    test('upPending alone keeps its meaning: a sign-in return uploads the picks on screen', () async {
      SharedPreferences.setMockInitialValues({'upPending': true}); final st = await _st();
      expect(await st.resumeUpload(), isTrue); expect(st.calls.length, 3);
    });

    test('logout in mid-upload stops after the photo in flight, records nothing more and clears upRun', () async {
      final st = await _st(); st.during = (id) async { if (id == _id(1)) await st.logout(); };
      await st.uploadPicks();
      expect(st.calls, [_id(0), _id(1)]); expect(await onDisk(st, _path(st)), [null, null, null]);
      expect(st.results[2024]!.map((p) => p.obj), [null, null, null]); expect(st.cart, isEmpty); expect(st.album, isEmpty);
      expect(await flag('upRun'), isNull); expect(st.busy, isFalse); expect(st.upOk, 0); expect(st.upMsg, '');
      SharedPreferences.setMockInitialValues({}); expect(await st.resumeUpload(), isFalse);
    });

    test('a sign-in return in mid-upload does not clear the upRun of the running upload', () async {
      final st = await _st(); bool? after; st.during = (id) async { if (id == _id(0)) { await st.resumeUpload(); after = await flag('upRun'); } };
      await st.uploadPicks(); expect(after, isTrue); expect(st.calls.length, 3); expect(await flag('upRun'), isNull);
    });

    test('logout drops the token before its first wait, so the loop cannot start another photo under the old account', () async {
      final st = await _st(); final f = st.logout(); expect(st.token, isNull); await f;
    });

    test('a token that changes in mid-upload ends the loop: nothing is recorded under the other account', () async {
      final st = await _st(); st.during = (id) async { if (id == _id(1)) st.token = 'other-demo-token'; };
      await st.uploadPicks();
      expect(st.calls, [_id(0), _id(1)]); expect(st.results[2024]![1].obj, isNull); expect(st.results[2024]![2].obj, isNull); expect(await flag('upRun'), isNull);
    });
  });
}
