import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:smileyon_app/cache.dart';

// Demo data only: fictional ids and years.
void main() {
  late Directory dir;
  setUp(() { dir = Directory.systemTemp.createTempSync(); });
  tearDown(() { dir.deleteSync(recursive: true); });

  test('round trip', () async {
    final f = ScanJobFile('${dir.path}/scan_job.json');
    await f.save(ScanJob(m: 'years', y: [2024, 2023], f: true, ids: ['a', 'b'], n: 2, d: 1, st: 'pause', t: 100));
    final j = (await f.load())!;
    expect([j.m, j.y, j.f, j.ids, j.n, j.d, j.st, j.t], ['years', [2024, 2023], true, ['a', 'b'], 2, 1, 'pause', 100]);
  });
  test('missing file loads as none', () async { expect(await ScanJobFile('${dir.path}/x.json').load(), isNull); });
  test('a file cut short by a kill loads as none', () async {
    File('${dir.path}/scan_job.json').writeAsStringSync('{"m":"all","y":[20');
    expect(await ScanJobFile('${dir.path}/scan_job.json').load(), isNull);
  });
  test('unknown mode, wrong types and negative counts load as none', () {
    expect(ScanJob.fromJson({'m': 'auto', 'y': [2024], 'f': false, 'n': 1, 'd': 0, 'st': 'run', 't': 1}), isNull);
    expect(ScanJob.fromJson({'m': 'all', 'y': 'x', 'f': false, 'n': 1, 'd': 0, 'st': 'run', 't': 1}), isNull);
    expect(ScanJob.fromJson({'m': 'all', 'y': [2024], 'f': false, 'n': -1, 'd': 0, 'st': 'run', 't': 1}), isNull);
    expect(ScanJob.fromJson([1, 2]), isNull);
  });
  test('clear removes the file and a second clear is harmless', () async {
    final f = ScanJobFile('${dir.path}/scan_job.json'); await f.save(ScanJob(m: 'all', y: [2024], f: false, n: 3, t: 1));
    await f.clear(); await f.clear(); expect(await f.load(), isNull);
  });
  final g = <JobPhoto>[(id: 'a', year: 2024, created: 10), (id: 'b', year: 2024, created: 30), (id: 'c', year: 2023, created: 20)];
  test('all: every unscanned photo, newest first', () {
    expect(jobTodo(ScanJob(m: 'all', y: [2024, 2023], f: false, n: 3, t: 1), gallery: g, scanned: {'b'}), ['c', 'a']);
  });
  test('years: stored ids in order, minus scanned and minus photos that left the gallery; no fresh sample', () {
    final j = ScanJob(m: 'years', y: [2024], f: false, ids: ['b', 'gone', 'a'], n: 3, t: 1);
    expect(jobTodo(j, gallery: g, scanned: {'b'}), ['a']);
    expect(jobTodo(j, gallery: g, scanned: {'a', 'b'}), isEmpty);
  });
  test('an empty gallery listing gives an empty to-do and does not throw', () {
    expect(jobTodo(ScanJob(m: 'all', y: [2024], f: false, n: 3, t: 1), gallery: const [], scanned: const {}), isEmpty);
  });
  test('saveDue', () { expect(saveDue(19999, 0), isFalse); expect(saveDue(20000, 0), isTrue); });
}
