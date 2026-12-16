// Dev-only scan-speed benchmark: runs detection settings ([kBenchRuns]) over one fixed sample of 200 gallery photos, keeps one file per finished run under
// <documents>/bench/, collects the owner's face marks and writes an aggregate export. Callers create it only when [Bench.enabled] (never in a release build).
// It never reads or writes scan_cache.json, faces.json or scan_job.json. Asset ids live only in bench/sample.json, boxes in the run files, embeddings only in
// <run>.private.json; the export and the log hold counts, timings and per-position figures, nothing that identifies a photo or a person.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:photo_manager/photo_manager.dart';
import 'analyzer.dart';
import 'bench_math.dart';
import 'people.dart';

typedef BenchRun = ({String name, DetCfg cfg, int phase});
typedef BenchAnalyze = Future<bool> Function(Shot s, {DetCfg cfg, int slot, FacesOut? onFaces});

/// The queue, in order. Phase 2 names end in '-B' and take their size from [Bench.bestPx] (px 0 here is a placeholder, never run).
const List<BenchRun> kBenchRuns = [
  (name: 'ref-a', cfg: DetCfg(), phase: 1),
  (name: 's1536', cfg: DetCfg(px: 1536), phase: 1),
  (name: 's1280', cfg: DetCfg(px: 1280), phase: 1),
  (name: 's1024', cfg: DetCfg(px: 1024), phase: 1),
  (name: 'noquick-2048', cfg: DetCfg(quickPass: false), phase: 1),
  (name: 'p2-2048', cfg: DetCfg(par: 2), phase: 1),
  (name: 'p3-2048', cfg: DetCfg(par: 3), phase: 1),
  (name: 'ref-b', cfg: DetCfg(), phase: 1),
  (name: 'mf04-B', cfg: DetCfg(px: 0, minFace: 0.04), phase: 2),
  (name: 'fast-B', cfg: DetCfg(px: 0, accurate: false), phase: 2),
  (name: 'noquick-B', cfg: DetCfg(px: 0, quickPass: false), phase: 2),
  (name: 'p2-B', cfg: DetCfg(px: 0, par: 2), phase: 2),
  (name: 'p3-B', cfg: DetCfg(px: 0, par: 3), phase: 2),
  (name: 'ref-c', cfg: DetCfg(), phase: 2),
  (name: 'noquick-p2', cfg: DetCfg(quickPass: false, par: 2), phase: 3),
  (name: 'p2-c', cfg: DetCfg(par: 2), phase: 3),
  (name: 'noquick-c', cfg: DetCfg(quickPass: false), phase: 3),
  (name: 'ref-d', cfg: DetCfg(), phase: 3),
];
/// Sizes the owner can choose as the best size.
const List<int> kBenchSizes = [2048, 1536, 1280, 1024];
/// Phase-2 runs that phase 1 already holds when the best size is 2048.
const Set<String> kBenchSkipAt2048 = {'noquick-B', 'p2-B', 'p3-B'};
/// Disputed faces asked at most ([Bench.disputes]).
const int kBenchMarkCap = 300;
const String kBenchRef = 'ref-a';
const String kBenchMissing = 'תמונה מהמדגם נמחקה מהגלריה, ההרצה נעצרה';
const String kBenchNeedFull = 'נדרשת גישה לכל התמונות';
const String kBenchTooFew = 'במדגם צריכות להיות 200 תמונות לפחות';
const String kBenchNoBest = 'קודם סמנו פנים ובחרו גודל';
const String kBenchNeedP1 = 'קודם השלימו את כל הרצות שלב 1';
const String kBenchLocked = 'אי אפשר לשנות את הגודל אחרי שהרצות שלב 2 התחילו';
const String kBenchLeft = 'המדידה הושהתה כי האפליקציה יצאה מהמסך. ההרצה שנקטעה תתחיל מחדש';
const String kBenchNoLarge = 'אין בגלריה מספיק תמונות גדולות לבניית המדגם';
const String kBenchReplacing = 'מחליף את המדגם...';
const String kBenchSwapFailed = 'החלפת המדגם נכשלה';
const String kBenchNoSampleFile = 'קובץ המדגם חסר, אי אפשר להמשיך';
const String kBenchReplaced = 'המדגם הוחלף';
const String kBenchForeign = 'נמצאו הרצות ממדגם אחר, הן לא ייכללו';

/// The sample's identity in the run files: 64-bit FNV-1a over the ids (UTF-8, one per line), as 16 hex digits. The hash only, never an id.
String sampleHash(List<String> ids) {
  var h = 0xcbf29ce484222325; for (final c in utf8.encode(ids.join('\n'))) { h ^= c; h *= 0x100000001b3; }
  return h.toUnsigned(64).toRadixString(16).padLeft(16, '0');
}

/// One finished run as read from its file: the photos (by sample position) and the figures the comparison needs beside them.
class _Run {
  final Map<String, dynamic> j; final List<BPhoto> ph; final List<bool> af, fr; final List<double> tech; final List<double?> sm, ey; final List<int?> saved, savedBig;
  _Run(this.j, this.ph, this.af, this.fr, this.tech, this.sm, this.ey, this.saved, this.savedBig);
  /// Photos with a result and at least one eligible face whose analysis gave no face records (the face model gave nothing for them).
  int get noVec { var c = 0; for (var i = 0; i < ph.length; i++) { if (ph[i].err == null && !fr[i] && ph[i].faces.any((f) => f.el)) c++; } return c; }
  /// The face model gave records for no photo of the run although some had eligible faces: its people, pair and similarity figures are not measured.
  bool get noModel { var el = 0; for (var i = 0; i < ph.length; i++) { if (ph[i].err == null && ph[i].faces.any((f) => f.el)) { el++; if (fr[i]) return false; } } return el > 0; }
  static _Run parse(Map<String, dynamic> j) {
    final ps = [for (final p in j['photos'] as List) p as Map];
    double? d(Object? x) => (x as num?)?.toDouble();
    int? sum(Map p, List<String> ks) { var t = 0; for (final k in ks) { final v = p[k]; if (v == null) return null; t += (v as num).toInt(); } return t; }
    final ph = <BPhoto>[for (final p in ps) (ms: (p['ms'] as num).toInt(), w: (p['w'] as num).toInt(), h: (p['h'] as num).toInt(), quick: p['q'] == true, err: p['err'] as String?,
        faces: <BFace>[for (final f in p['f'] as List) (b: [for (final x in f['b'] as List) (x as num).toDouble()], wPx: (f['w'] as num).toDouble(), el: f['el'] == true, smile: d(f['s']), eyes: d(f['e']))],
        sharp: (p['sh'] as num).toInt(), expo: (p['ex'] as num).toInt(), hash: (p['hs'] as num).toInt(), tSec: (p['t'] as num).toInt())];
    return _Run(j, ph, [for (final p in ps) p['af'] == true], [for (final p in ps) p['fr'] != false], [for (final p in ps) d(p['tech']) ?? 0], [for (final p in ps) d(p['sm'])], [for (final p in ps) d(p['ey'])],
        [for (final p in ps) sum(p, ['tq', 'ti', 'td', 'tp'])], [for (final p in ps) sum(p, ['ti', 'td'])]);
  }
}

typedef _Mark = ({int i, List<double> b, String v});
typedef _Priv = List<Map<int, ({Int8List? e, int p})>>; // per photo: face index -> vector and person id

class Bench extends ChangeNotifier {
  /// [priv]: the app documents directory (files go to priv/bench). [pub]: the app's external files directory, or null (export only in the log, no hold file).
  /// Every plugin touchpoint is injected, with production defaults: [analyze], [list] (the gallery), [nowMs] (epoch ms), [rss] (resident memory),
  /// [full] (full gallery access), [frames] (registers a frame timings callback and returns its unregister), [wait] (cool-down and hold sleeps), [log] (logcat),
  /// [timing] (Analyzer.timing).
  Bench({required this.priv, required this.pub, BenchAnalyze? analyze, Future<List<Shot>> Function()? list, int Function()? nowMs, int Function()? rss, this.coolMs = 300000,
      Future<bool> Function()? full, VoidCallback Function(TimingsCallback cb)? frames, Future<void> Function(Duration d)? wait, void Function(String line)? log, ScanTiming Function()? timing})
      : _analyze = analyze ?? Analyzer.analyze, _list = list ?? Analyzer.list, _now = nowMs ?? _wallNow, _rss = rss ?? _procRss, _full = full ?? _askFull,
        _frames = frames ?? _schedFrames, _wait = wait ?? _sleep, _log = log ?? _debugLog, _timing = timing ?? _anTiming;

  static const enabled = !kReleaseMode;
  final Directory priv; final Directory? pub; final int coolMs;
  final BenchAnalyze _analyze; final Future<List<Shot>> Function() _list; final int Function() _now, _rss; final Future<bool> Function() _full;
  final VoidCallback Function(TimingsCallback cb) _frames; final Future<void> Function(Duration d) _wait; final void Function(String line) _log; final ScanTiming Function() _timing;

  /// [cooling]: in the cool-down or waiting (for the hold file or for the app to be in front) before a run; [coolSec]: seconds waited so far in it.
  /// [runPos] of [runCnt]: the run in progress among those this [runQueue] call runs.
  /// [newSample] is in progress: every other action is refused until it ends.
  bool replacing = false;
  bool running = false, cooling = false; String? runName; int done = 0, total = 0, runPos = 0, runCnt = 0, coolSec = 0; String msg = '';
  int? bestPx;
  List<String>? _sample; String? _hash; int? _min; final Map<String, _Run> _runs = {}; final Set<String> _other = {}; List<_Mark> _marks = []; bool _stop = false; String _why = '';
  /// The app is in front ([setForeground]); a run in progress was cut by the app leaving ([_cut]); [_measuring]: inside [_runOne].
  bool _front = true, _cut = false, _measuring = false;
  /// marks.json / best.json belong to another sample (another or no hash): ignored, and moved aside (<name>.other.json) before a new one is written.
  bool _oldMarks = false, _oldBest = false;
  /// The sample's asset ids in order (null before [prepare]); position i is "photo i" everywhere else.
  List<String>? get sample => _sample;
  /// The minimum short side (px) the sample was built from ([newSample]); null for a sample built from the whole gallery.
  int? get sampleMin => _min;
  /// [stop] was asked and the run has not ended yet (the photo(s) in flight finish first).
  bool get stopping => running && _stop;
  /// Marks stored (answers given so far, also those that no longer attach to a face).
  int get answered => _marks.length;
  /// Run files of another sample (their hash differs from the sample's, or they have none), in queue order: not finished, left out of every comparison.
  List<String> get foreign => [for (final r in kBenchRuns) if (_other.contains(r.name)) r.name];
  /// Some file under bench/ (a run, the marks or the best size) belongs to another sample and is left out ([kBenchForeign]).
  bool get otherSample => _other.isNotEmpty || _oldMarks || _oldBest;

  /// Whether the app is in front (resumed or inactive), told by the app's lifecycle. Leaving during a run discards that run; the queue then waits for the
  /// app to be in front again and runs it again after a full cool-down. Leaving during a cool-down discards nothing: the next run waits for the app.
  void setForeground(bool front) { _front = front; if (!front && running && _measuring && !_stop) _cut = true; }

  static int _wallNow() => DateTime.now().millisecondsSinceEpoch;
  static int _procRss() => ProcessInfo.currentRss;
  static Future<void> _sleep(Duration d) => Future<void>.delayed(d);
  static void _debugLog(String s) => debugPrint(s);
  static ScanTiming _anTiming() => Analyzer.timing;
  static Future<bool> _askFull() async => (await PhotoManager.requestPermissionExtend(requestOption: const PermissionRequestOption(androidPermission: AndroidPermission(type: RequestType.image, mediaLocation: false)))).isAuth;
  static VoidCallback _schedFrames(TimingsCallback cb) { final b = SchedulerBinding.instance; b.addTimingsCallback(cb); return () => b.removeTimingsCallback(cb); }

  Directory get _dir => Directory('${priv.path}/bench');
  File _f(String n) => File('${_dir.path}/$n');
  bool _has(String name) { if (_other.contains(name)) return false; try { return _f('$name.json').existsSync(); } catch (_) { return false; } }
  /// Names of runs with a complete result file, in queue order.
  List<String> get finished => [for (final r in kBenchRuns) if (_has(r.name)) r.name];
  /// Every phase-1 run has a complete result file.
  bool get phase1Done => kBenchRuns.every((r) => r.phase != 1 || _has(r.name));

  /// The runs of [phase] as they would run now: '-B' runs at [bestPx]; at 2048 the three that phase 1 holds are left out. Empty for phase 2 while [bestPx] is null.
  List<BenchRun> planned(int phase) {
    if (phase == 3) return [if (!_has(kBenchRef)) kBenchRuns.first, for (final r in kBenchRuns) if (r.phase == 3) r];
    if (phase == 2 && bestPx == null) return const [];
    return [for (final r in kBenchRuns) if (r.phase == phase && !(bestPx == 2048 && kBenchSkipAt2048.contains(r.name)))
      r.name.endsWith('-B') ? (name: r.name, cfg: DetCfg(px: bestPx!, accurate: r.cfg.accurate, minFace: r.cfg.minFace, quickPass: r.cfg.quickPass, par: r.cfg.par), phase: r.phase) : r];
  }

  Future<void> _put(String name, Object data) async { final t = _f('$name.tmp'); await t.writeAsString(jsonEncode(data), flush: true); await t.rename(_f(name).path); }
  Future<Object?> _get(String name) async { final f = _f(name); return await f.exists() ? jsonDecode(await f.readAsString()) : null; }

  /// Loads the sample (or creates it from the gallery listing), the best size, the marks and the finished runs. False with [msg] when it cannot.
  Future<bool> prepare() async {
    msg = '';
    try {
      if (!await _full()) { msg = kBenchNeedFull; return false; }
      await _dir.create(recursive: true);
      await for (final f in _dir.list()) { if (f is File && f.path.endsWith('.tmp')) { try { await f.delete(); } catch (_) {} } } // left by a process killed mid-write
      final sj = await _get('sample.json');
      if (sj is Map) { _sample = [for (final x in sj['ids'] as List) x as String]; _min = (sj['min'] as num?)?.toInt(); }
      else {
        await for (final f in _dir.list()) { if (f is File && f.path.endsWith('.json')) { msg = kBenchNoSampleFile; return false; } } // run, marks or best files without their sample: never start another sample over them
        final all = await _list(); final ids = all.length < 200 ? null : pickSample([for (final s in all) (id: s.a.id, date: s.date)]);
        if (ids == null) { msg = all.length < 200 ? kBenchTooFew : 'אין בגלריה מספיק תמונות רצופות לבניית המדגם'; return false; }
        await _put('sample.json', {'v': 1, 'ids': ids}); _sample = ids;
      }
      _hash = sampleHash(_sample!);
      final bj = await _get('best.json'); _oldBest = bj is Map && bj['sh'] != _hash; bestPx = bj is Map && !_oldBest ? (bj['px'] as num?)?.toInt() : null;
      final mj = await _get('marks.json'); _oldMarks = mj is Map && mj['sh'] != _hash;
      _marks = mj is Map && !_oldMarks ? [for (final m in mj['m'] as List) (i: (m['i'] as num).toInt(), b: [for (final x in m['b'] as List) (x as num).toDouble()], v: m['v'] as String)] : [];
      for (final n in finished) {
        if (_runs.containsKey(n)) continue;
        try { final j = (await _get('$n.json')) as Map<String, dynamic>; if (j['sh'] != _hash) { _other.add(n); continue; } _runs[n] = _Run.parse(j); } catch (_) {}
      }
      if (otherSample) msg = kBenchForeign;
      return true;
    } catch (_) { msg = 'הכנת המדגם נכשלה'; return false; }
    finally { notifyListeners(); }
  }

  /// Builds a new sample from the gallery photos whose original short side is at least [minShort] and moves every file of the current sample (sample, best size,
  /// marks, run files, private files, files of other samples) into bench/old-<its hash>[-2...] (renamed, never deleted); export.json is not touched. False with
  /// [msg], and nothing on disk changed, while a run is in progress, without full access, or with too few large photos.
  Future<bool> newSample({int minShort = 2000}) async {
    if (running || replacing) { msg = replacing ? kBenchReplacing : 'אי אפשר להחליף את המדגם באמצע הרצה'; notifyListeners(); return false; }
    replacing = true; msg = ''; notifyListeners();
    try {
      if (!await _full()) { msg = kBenchNeedFull; notifyListeners(); return false; }
      final all = [for (final s in await _list()) if (math.min(s.a.width, s.a.height) >= minShort) s];
      final ids = all.length < 200 ? null : pickSample([for (final s in all) (id: s.a.id, date: s.date)]);
      if (ids == null) { msg = kBenchNoLarge; notifyListeners(); return false; }
      await _dir.create(recursive: true);
      final files = <File>[]; await for (final f in _dir.list()) { if (f is File && !f.path.endsWith('.tmp')) files.add(f); }
      if (files.isNotEmpty) {
        final sj = await _get('sample.json'); final h = _hash ?? (sj is Map ? sampleHash([for (final x in sj['ids'] as List) x as String]) : 'unknown');
        var d = Directory('${_dir.path}/old-$h'), n = 2; while (await d.exists()) { d = Directory('${_dir.path}/old-$h-${n++}'); }
        await d.create();
        files.sort((a, b) => (a.path.endsWith('/sample.json') ? 1 : 0) - (b.path.endsWith('/sample.json') ? 1 : 0)); // sample.json last
        for (final f in files) { await f.rename('${d.path}/${f.uri.pathSegments.last}'); }
      }
      await _put('sample.json', {'v': 1, 'ids': ids, 'min': minShort});
      _runs.clear(); _other.clear(); _marks = []; _oldMarks = false; _oldBest = false; bestPx = null; _sample = ids; _hash = sampleHash(ids); _min = minShort; msg = kBenchReplaced;
      return true;
    } catch (_) { _runs.clear(); _other.clear(); _marks = []; _oldMarks = false; _oldBest = false; bestPx = null; _sample = null; _hash = null; _min = null; msg = kBenchSwapFailed; return false; }
    finally { replacing = false; notifyListeners(); }
  }

  /// Runs every unfinished run of [phase] in order, each after the cool-down and while no hold file exists. Stops at the first run that cannot complete.
  Future<void> runQueue(int phase) async {
    if (running || replacing) return;
    if (_sample == null && !await prepare()) return;
    if (phase == 2 && !phase1Done) { msg = kBenchNeedP1; notifyListeners(); return; }
    if (phase == 2 && bestPx == null) { msg = kBenchNoBest; notifyListeners(); return; }
    final todo = [for (final r in planned(phase)) if (!_has(r.name)) r];
    running = true; _stop = false; _why = ''; _cut = false; msg = ''; runCnt = todo.length; runPos = 0; notifyListeners();
    var k = 0;
    try {
      while (k < todo.length) {
        final r = todo[k]; runPos = k + 1; runName = r.name; done = 0; total = _sample!.length; notifyListeners();
        if (!await _coolDown()) break;
        if (await _runOne(r)) { k++; if (msg == kBenchLeft) msg = ''; continue; }
        if (!_cut || _stop) break;
        // the app left during the run: it was discarded; wait for the app, then the same run again after a full cool-down
        _cut = false; done = 0; msg = kBenchLeft; notifyListeners();
        while (!_stop && !_front) { await _wait(const Duration(seconds: 1)); }
        if (_stop) break;
      }
      if (!_stop && k == todo.length) msg = 'השלב הסתיים';
    } catch (_) { if (msg.isEmpty || msg == kBenchLeft) msg = 'המדידה נכשלה'; }
    finally { if (_stop) msg = _why.isNotEmpty ? _why : 'המדידה נעצרה'; running = false; cooling = false; coolSec = 0; runName = null; _stop = false; _why = ''; _cut = false; notifyListeners(); }
  }

  /// Ends after the photo(s) in flight; the partial run is discarded. [why], when given, is the [msg] once the run has ended (otherwise 'המדידה נעצרה').
  void stop([String why = '']) { if (!running) return; _stop = true; if (why.isNotEmpty) _why = why; notifyListeners(); }

  /// The cool-down ([coolMs], in steps of a second), then every second while the app is not in front and every 5 s while pub/bench/hold exists.
  /// [coolSec] counts the seconds waited (wall clock). False when stopped meanwhile.
  Future<bool> _coolDown() async {
    final t0 = _now(); cooling = true; coolSec = 0; notifyListeners();
    Future<void> step(Duration d) async { await _wait(d); coolSec = math.max(0, (_now() - t0) ~/ 1000); notifyListeners(); }
    var left = coolMs; while (left > 0 && !_stop) { final d = math.min(left, 1000); await step(Duration(milliseconds: d)); left -= d; }
    final p = pub, hold = p == null ? null : File('${p.path}/bench/hold');
    bool held() { try { return hold != null && hold.existsSync(); } catch (_) { return false; } }
    while (!_stop) { if (!_front) { await step(const Duration(seconds: 1)); } else if (held()) { await step(const Duration(seconds: 5)); } else { break; } }
    cooling = false; coolSec = 0; notifyListeners(); return !_stop;
  }

  int? _rssNow() { try { return _rss(); } catch (_) { return null; } }
  static double? _fin(double? x) => x == null || x.isFinite ? x : null;

  /// One run over the sample: fresh Shots from the current listing, [DetCfg.par] analyses in flight with their own slots. Its files are written at the end only.
  /// [_cut] is cleared when a run starts and when it ends saved: a leave during its final write must not mark the next run as cut.
  Future<bool> _runOne(BenchRun r) async { _cut = false; _measuring = true; try { final ok = await _measure(r); if (ok) _cut = false; return ok; } finally { _measuring = false; } }
  Future<bool> _measure(BenchRun r) async {
    if (!_front) { _cut = true; return false; } // the app left after the cool-down, before the run began
    List<Shot> shots; try { shots = await _list(); } catch (_) { msg = 'קריאת הגלריה נכשלה'; return false; }
    final byId = {for (final s in shots) s.a.id: s}, ss = <Shot>[];
    for (final id in _sample!) { final s = byId[id]; if (s == null) { msg = kBenchMissing; notifyListeners(); return false; } ss.add(s); }
    Analyzer.newScan();
    final n = ss.length, res = List<({Map<String, dynamic> j, List<Int8List?> vs})?>.filled(n, null);
    var fN = 0, fWorst = 0, fSlow = 0;
    final unreg = _frames((ts) { for (final t in ts) { fN++; final us = t.totalSpan.inMicroseconds; if (us > fWorst) fWorst = us; if (us > 32000) fSlow++; } });
    int? rssMax = _rssNow(); var next = 0; final start = _now();
    Future<void> worker(int slot) async {
      while (!_stop && !_cut) { final i = next++; if (i >= n) return; res[i] = await _one(ss[i], r.cfg, slot); final m = _rssNow(); if (m != null && (rssMax == null || m > rssMax!)) rssMax = m; done++; notifyListeners(); }
    }
    try { await Future.wait([for (var w = 0; w < math.max(1, r.cfg.par); w++) worker(w)]); }
    finally { try { unreg(); } catch (_) {} await Analyzer.closeExtra(); }
    final end = _now();
    if (_stop || _cut || res.any((x) => x == null)) return false;
    // people: the run's embedded faces clustered at normal sensitivity; person id per face into the private file
    final pe = People()..sens = 1; final keep = <List<int>>[]; // per photo: face indexes given to People, in order
    for (var i = 0; i < n; i++) {
      final vs = res[i]!.vs, fs = res[i]!.j['f'] as List, ks = <int>[], recs = <FaceRec>[];
      for (var k = 0; k < vs.length; k++) { final v = vs[k]; if (v == null || v.length != 128) continue; ks.add(k); recs.add(FaceRec(b: [...(fs[k]['b'] as List<double>)], e: v, q: (fs[k]['w'] as double))); }
      keep.add(ks); pe.add('$i', recs);
    }
    pe.finish();
    final pv = [for (var i = 0; i < n; i++) [
      for (var k = 0; k < res[i]!.vs.length; k++) if (res[i]!.vs[k] != null) {'f': k, 'e': base64Encode(res[i]!.vs[k]!.buffer.asUint8List(res[i]!.vs[k]!.offsetInBytes, res[i]!.vs[k]!.length)), 'p': keep[i].contains(k) ? (pe.face(faceKey('$i', keep[i].indexOf(k)))?.p ?? -1) : -1}]];
    final t = _timing();
    final j = <String, dynamic>{'v': 1, 'sh': _hash, 'name': r.name, 'phase': r.phase, 'cfg': r.cfg.toJson(), 'start': start, 'end': end, 'wallMs': end - start,
      'timing': {'n': t.n, 'quickN': t.quickN, 'base': t.base, 'quick': t.quick, 'bigImg': t.bigImg, 'bigDet': t.bigDet, 'people': t.people},
      'rssMax': rssMax, 'frames': {'n': fN, 'worstMs': fWorst / 1000, 'over32': fSlow}, 'people': pe.shown().length, 'photos': [for (final x in res) x!.j]};
    try { await _put('${r.name}.private.json', {'v': 1, 'photos': pv}); await _put('${r.name}.json', j); } // the run file last: it existing means complete
    catch (_) { msg = 'שמירת ההרצה נכשלה'; try { await _f('${r.name}.private.json').delete(); } catch (_) {} return false; }
    _runs[r.name] = _Run.parse(j); _other.remove(r.name);
    return true;
  }

  /// One photo: wall time of its own analyze call, its faces as found (eligible by the product's rule) and the vectors of the eligible ones (parallel to the faces).
  /// Analysis false or thrown: err, no faces (af = analysis failed). Detection failed: err = the Shot's detection error. Timing deltas only with par 1 (they overlap otherwise).
  Future<({Map<String, dynamic> j, List<Int8List?> vs})> _one(Shot s, DetCfg cfg, int slot) async {
    List<RawFace>? raws; var w = 0, h = 0, quick = false; String? err; var af = false;
    final t0 = _timing(), a = _now();
    try {
      final ok = await _analyze(s, cfg: cfg, slot: slot, onFaces: (r, ww, hh, q) { raws = r; w = ww; h = hh; quick = q; });
      if (!ok) { err = 'analysis returned false'; af = true; } else if (s.detErr != null) { err = s.detErr; }
    } catch (e) { err = errText(e); af = true; }
    final ms = _now() - a, t1 = _timing(), one = cfg.par <= 1;
    final rs = err == null ? (raws ?? const <RawFace>[]) : const <RawFace>[]; if (raws == null || err != null) { w = af ? 0 : s.dw; h = af ? 0 : s.dh; quick = false; }
    final el = eligibleFaces(rs), recs = err == null ? (s.faceRecs ?? const <FaceRec>[]) : const <FaceRec>[], used = <int>{};
    final fs = <Map<String, dynamic>>[], vs = <Int8List?>[];
    for (final f in rs) {
      final b = w > 0 && h > 0 ? normBox(f.l, f.t, f.r, f.b, w, h) : <double>[0, 0, 0, 0], e = el.contains(f);
      fs.add({'b': b, 'w': f.r - f.l, 'el': e, 's': _fin(f.smile), 'e': _fin(f.eyes)});
      Int8List? v; if (e) { for (var k = 0; k < recs.length; k++) { if (!used.contains(k) && listEquals(recs[k].b, b)) { used.add(k); v = recs[k].e; break; } } }
      vs.add(v);
    }
    return (j: <String, dynamic>{'ms': ms, 'w': w, 'h': h, 'q': quick, 'err': err, 'af': af, 'fr': err == null && s.faceRecs != null, 'sh': s.sharp, 'ex': s.expo, 'hs': s.hash, 't': s.date.millisecondsSinceEpoch ~/ 1000,
      'tech': _fin(s.tech) ?? 0, 'sm': af ? null : _fin(s.smile), 'ey': af ? null : _fin(s.eyes),
      'tq': one ? t1.quick - t0.quick : null, 'ti': one ? t1.bigImg - t0.bigImg : null, 'td': one ? t1.bigDet - t0.bigDet : null, 'tp': one ? t1.people - t0.people : null, 'f': fs}, vs: vs);
  }

  // ---- comparison ----

  List<String> get _done => [for (final r in kBenchRuns) if (_runs.containsKey(r.name)) r.name];
  ({List<List<double>> boxes, List<List<int?>> found}) _union(int i, List<String> names) => unionFaces([for (final nm in names) _runs[nm]!.ph[i]]);
  /// Eligible in any run that found it.
  bool _elU(int i, List<int?> row, List<String> names) { for (var r = 0; r < row.length; r++) { final k = row[r]; if (k != null && k >= 0 && _runs[names[r]]!.ph[i].faces[k].el) return true; } return false; }
  /// The marks of photo [i] assigned to its union faces (best overlap first, IoU >= 0.4, each mark and face once): per union face its answer or null.
  List<int?> _markIdx(int i, List<List<double>> boxes) {
    final out = List<int?>.filled(boxes.length, null), c = <({int m, int u, double v})>[];
    for (var m = 0; m < _marks.length; m++) { if (_marks[m].i != i) continue; for (var u = 0; u < boxes.length; u++) { final v = iou(_marks[m].b, boxes[u]); if (v >= 0.4) c.add((m: m, u: u, v: v)); } }
    c.sort((x, y) { final d = y.v.compareTo(x.v); return d != 0 ? d : (x.m != y.m ? y.m.compareTo(x.m) : x.u.compareTo(y.u)); }); // equal overlap: the later mark wins
    final usedM = <int>{}; for (final x in c) { if (usedM.contains(x.m) || out[x.u] != null) continue; usedM.add(x.m); out[x.u] = x.m; }
    return out;
  }

  /// Disputed union faces over the finished runs that carry no mark: eligible in any run first, then by box width (normalised) descending, then photo and
  /// face; at most [kBenchMarkCap] minus the answers given so far (every stored mark counts, also one that no longer attaches to a union face), so the owner
  /// is never asked more than [kBenchMarkCap] faces in total. face = index of the union face in its photo, for display only: it can change when a run
  /// finishes, so [mark] takes the box.
  List<({int photo, int face, List<double> box})> disputes() {
    final names = _done, s = _sample; if (s == null || names.length < 2) return [];
    final all = <({int photo, int face, List<double> box, bool el, bool marked})>[];
    for (var i = 0; i < s.length; i++) {
      final u = _union(i, names), mk = _markIdx(i, u.boxes);
      for (var k = 0; k < u.boxes.length; k++) { if (disputed(u.found[k])) all.add((photo: i, face: k, box: u.boxes[k], el: _elU(i, u.found[k], names), marked: mk[k] != null)); }
    }
    all.sort((a, b) { if (a.el != b.el) return a.el ? -1 : 1; final c = (b.box[2] - b.box[0]).compareTo(a.box[2] - a.box[0]); if (c != 0) return c; return a.photo != b.photo ? a.photo.compareTo(b.photo) : a.face.compareTo(b.face); });
    return [for (final d in all.where((d) => !d.marked).take(math.max(0, kBenchMarkCap - _marks.length))) (photo: d.photo, face: d.face, box: d.box)];
  }

  /// Moves a file of another sample aside once, so writing this sample's file does not delete it.
  Future<void> _aside(String name) async { final f = _f('$name.json'); if (await f.exists()) await f.rename(_f('$name.other.json').path); }
  Future<void> _saveMarks() async { if (_oldMarks) { await _aside('marks'); _oldMarks = false; } await _put('marks.json', {'v': 1, 'sh': _hash, 'm': [for (final m in _marks) {'i': m.i, 'b': m.b, 'v': m.v}]}); }

  /// The owner's answer for the face of photo [photo] shown with [box] (as [disputes] returned it): 'f' face, 'n' not a face, 'u' not sure. Stored with that box
  /// and attached to union faces by IoU >= 0.4, like every stored mark, so a run finishing in between cannot move it to another face. A face answered again
  /// (the mark attached to the same union face, or with no such face, a mark of the photo overlapping the box at IoU >= 0.4) keeps the newer answer.
  Future<void> mark(int photo, List<double> box, String v) async {
    final names = _done; if (replacing || !const {'f', 'n', 'u'}.contains(v) || _sample == null || photo < 0 || photo >= _sample!.length || names.isEmpty || box.length != 4) return;
    final u = _union(photo, names); var best = -1; var bv = 0.4;
    for (var k = 0; k < u.boxes.length; k++) { final x = iou(box, u.boxes[k]); if (x >= bv) { bv = x; best = k; } }
    int? old = best >= 0 ? _markIdx(photo, u.boxes)[best] : null;
    if (old == null && best < 0) { for (var m = _marks.length - 1; m >= 0; m--) { if (_marks[m].i == photo && iou(_marks[m].b, box) >= 0.4) { old = m; break; } } }
    if (old != null) _marks.removeAt(old);
    _marks.add((i: photo, b: [...box], v: v)); await _saveMarks(); notifyListeners();
  }

  Future<void> unmarkLast() async { if (_marks.isEmpty || replacing) return; _marks.removeLast(); await _saveMarks(); notifyListeners(); }

  /// Sets the size phase 2 runs at. Refused ([msg]) before every phase-1 run is complete, and once any '-B' run file exists (a finished phase-2 run would
  /// otherwise be compared with runs at another size); asking again for the current size is not a change and returns normally.
  Future<void> setBest(int px) async {
    if (!kBenchSizes.contains(px) || replacing) return;
    if (px == bestPx) { msg = ''; notifyListeners(); return; }
    if (!phase1Done) { msg = kBenchNeedP1; notifyListeners(); return; }
    if (kBenchRuns.any((r) => r.name.endsWith('-B') && _has(r.name))) { msg = kBenchLocked; notifyListeners(); return; }
    await _dir.create(recursive: true); if (_oldBest) { await _aside('best'); _oldBest = false; } await _put('best.json', {'v': 1, 'sh': _hash, 'px': px}); bestPx = px; msg = ''; notifyListeners();
  }

  Future<_Priv?> _priv(String name) async {
    try {
      final j = await _get('$name.private.json'); if (j is! Map) return null;
      return [for (final p in j['photos'] as List) {for (final f in p as List) (f['f'] as num).toInt(): (e: f['e'] == null ? null : Int8List.fromList(base64Decode(f['e'] as String)), p: (f['p'] as num).toInt())}];
    } catch (_) { return null; }
  }

  /// People shown (3 faces or more) by the person ids of a private file; null when the file is missing or unreadable.
  static int? _shown(_Priv? pv) { if (pv == null) return null; final c = <int, int>{}; for (final ph in pv) { for (final f in ph.values) { if (f.p >= 0) c[f.p] = (c[f.p] ?? 0) + 1; } } return c.values.where((x) => x >= kMinFaces).length; }

  /// Aggregates only (see the export keys in the tests): written to pub/bench/export.json and logged between SMYBENCH-BEGIN and SMYBENCH-END.
  /// A figure that was not measured is null, never 0: people shown when the run's private file is missing or unreadable or the face model gave nothing in
  /// that run ([_Run.noModel]); changed pairs when fewer than 2 faces match or either run lacks its private file or its model; mean and 10th-percentile
  /// similarity when no matched face has a vector in both runs; rssMax when no memory sample was read; worstMs and over32 when no frame was reported.
  /// Definitions the report quotes:
  /// - missed / missedEl / markedFEl count a union face as eligible when it is eligible in ANY run that found it; falseEl uses the run's OWN eligible flag
  ///   for the face it found.
  /// - real = union faces taken as real: found by every run that has a result for that photo (undisputed; such faces are ASSUMED real, so a false detection
  ///   that every run makes is invisible to this method) plus disputed faces marked 'f'; realEl = the same, eligible in any run (missedEl's rule). Both are
  ///   over all finished runs and the same for every run (top level, in 'marks').
  /// - asked = every mark stored (answers given, also orphaned ones); unmarked = disputed union faces with no mark (over the cap or not yet answered);
  ///   orphanMarks = stored marks that attach to no union face at IoU >= 0.4 any more.
  /// - refEl = union faces taken as real (undisputed, or disputed and marked 'f') that are eligible in the reference, over the photos where the run has a
  ///   result (so the denominator is per run); elLost = those the run did not find, or found but not as eligible (0 for the reference itself).
  /// - unanswered disputed faces (no mark, or 'u'): unkLost = found by the reference and not by the run; unkElLost = eligible in the reference and not found
  ///   by the run as eligible; unkFound / unkFoundEl = found by the run (eligible by its own flag) and not by the reference. Over photos where both have a result.
  /// - changed pairs (pairChange) are over faces matched to the reference, eligible in both runs and with a person id (a vector) in both.
  /// - duplicate simulation (dup): an unknown smile or eyes value counts as lower than any measured one when comparing the two keepers ('worse').
  /// - noVec = photos with a result and at least one eligible face whose analysis gave no face records (Shot.faceRecs null).
  Future<void> writeExport() async {
    if (replacing) return;
    final names = _done, n = _sample?.length ?? 0, pvs = {for (final nm in names) nm: await _priv(nm)}, ri = names.indexOf(kBenchRef);
    final us = [for (var i = 0; i < n; i++) _union(i, names)], mks = [for (var i = 0; i < n; i++) _markIdx(i, us[i].boxes)];
    String? mv(int i, int u) { final m = mks[i][u]; return m == null ? null : _marks[m].v; }
    final runs = <Map<String, dynamic>>[];
    for (var r = 0; r < names.length; r++) {
      final run = _runs[names[r]]!, j = run.j, ph = run.ph;
      final o = <String, dynamic>{for (final k in ['name', 'phase', 'cfg', 'start', 'end', 'wallMs', 'timing', 'rssMax', 'frames']) k: j[k]};
      final fr = j['frames']; if (fr is Map && fr['n'] == 0) o['frames'] = {...fr, 'worstMs': null, 'over32': null};
      o['people'] = run.noModel ? null : _shown(pvs[names[r]]); o['noVec'] = run.noVec; o['n'] = ph.length; o['errors'] = ph.where((p) => p.err != null).length;
      o['faces'] = ph.fold<int>(0, (a, p) => a + p.faces.length); o['eligible'] = ph.fold<int>(0, (a, p) => a + p.faces.where((f) => f.el).length);
      o['ms'] = [for (final p in ph) p.ms]; o['qk'] = [for (final p in ph) p.quick]; o['fc'] = [for (final p in ph) p.faces.length]; o['ec'] = [for (final p in ph) p.faces.where((f) => f.el).length]; o['err'] = [for (final p in ph) p.err != null];
      o['cmp'] = ri < 0 ? null : _cmp(r, ri, names, us, mv, pvs);
      runs.add(o);
    }
    var disp = 0, marked = 0, attached = 0, real = 0, realEl = 0; final mc = {'f': 0, 'n': 0, 'u': 0};
    for (var i = 0; i < n; i++) {
      for (var u = 0; u < us[i].boxes.length; u++) {
        final row = us[i].found[u], v = mv(i, u); if (v != null) attached++;
        final isReal = disputed(row) ? v == 'f' : row.any((x) => x != null && x >= 0); if (isReal) { real++; if (_elU(i, row, names)) realEl++; }
        if (!disputed(row)) continue; disp++; if (v != null) { marked++; mc[v] = mc[v]! + 1; }
      }
    }
    final out = <String, dynamic>{'v': 1, 'photos': n, 'runs': runs, 'marks': {'disputed': disp, 'asked': _marks.length, 'marked': marked, 'unmarked': disp - marked,
      'orphanMarks': _marks.length - attached, 'real': real, 'realEl': realEl, 'mf': mc['f'], 'mn': mc['n'], 'mu': mc['u']},
      'dup': ri < 0 ? null : {'all': _dupSim(_runs[kBenchRef]!, pvs[kBenchRef], 2), 'g3': _dupSim(_runs[kBenchRef]!, pvs[kBenchRef], 3)}};
    final text = jsonEncode(out);
    _log('SMYBENCH-BEGIN'); for (var k = 0; k < text.length; k += 800) { _log(text.substring(k, math.min(text.length, k + 800))); } _log('SMYBENCH-END');
    final p = pub;
    if (p == null) { msg = 'התוצאות נכתבו ליומן בלבד'; notifyListeners(); return; }
    try { final d = Directory('${p.path}/bench'); await d.create(recursive: true); final t = File('${d.path}/export.json.tmp'); await t.writeAsString(text, flush: true); await t.rename('${d.path}/export.json'); msg = 'התוצאות נשמרו'; }
    catch (_) { msg = 'שמירת הייצוא נכשלה, התוצאות ביומן'; }
    notifyListeners();
  }

  /// Run [r] against the reference [ri] over the union faces: counts, marks, person pairs and vector similarity of matched faces.
  Map<String, dynamic> _cmp(int r, int ri, List<String> names, List<({List<List<double>> boxes, List<List<int?>> found})> us, String? Function(int, int) mv, Map<String, _Priv?> pvs) {
    final run = _runs[names[r]]!, ref = _runs[names[ri]]!, pr = pvs[names[r]], p0 = pvs[names[ri]];
    var found = 0, foundEl = 0, lost = 0, lostEl = 0, added = 0, addedEl = 0, missed = 0, missedEl = 0, fN = 0, fEl = 0, mF = 0, mFEl = 0, mN = 0, unm = 0;
    var refEl = 0, elLost = 0, uL = 0, uLEl = 0, uF = 0, uFEl = 0;
    final pa = <int>[], pb = <int>[], sims = <double>[];
    for (var i = 0; i < us.length; i++) {
      final ph = run.ph[i]; if (ph.err == null) { found += ph.faces.length; foundEl += ph.faces.where((f) => f.el).length; }
      for (var u = 0; u < us[i].boxes.length; u++) {
        final row = us[i].found[u], fr = row[r], f0 = row[ri]; if (fr == null) continue;
        final elU = _elU(i, row, names), v = mv(i, u), rEl = fr >= 0 && ph.faces[fr].el;
        if (v == 'f') { mF++; if (elU) mFEl++; if (fr < 0) { missed++; if (elU) missedEl++; } }
        if (v == 'n') { mN++; if (fr >= 0) { fN++; if (rEl) fEl++; } }
        if (v == null && disputed(row)) unm++;
        if (f0 == null) continue;
        final e0 = f0 >= 0 && ref.ph[i].faces[f0].el, dis = disputed(row), unk = dis && (v == null || v == 'u');
        if (e0 && (!dis || v == 'f')) { refEl++; if (!rEl) elLost++; } // real, eligible in the reference: lost unless the run found it eligible
        if (unk && f0 >= 0 && fr < 0) uL++;
        if (unk && e0 && !rEl) uLEl++;
        if (unk && f0 < 0 && fr >= 0) { uF++; if (rEl) uFEl++; }
        if (f0 >= 0 && fr < 0) { lost++; if (e0) lostEl++; }
        if (f0 < 0 && fr >= 0) { added++; if (rEl) addedEl++; }
        if (f0 >= 0 && fr >= 0) {
          final a = p0?[i][f0], b = pr?[i][fr];
          if (e0 && rEl && a != null && b != null && a.p >= 0 && b.p >= 0) { pa.add(a.p); pb.add(b.p); }
          if (a?.e != null && b?.e != null) sims.add(sim(a!.e!, b!.e!));
        }
      }
    }
    final noM = run.noModel || ref.noModel; if (noM) sims.clear();
    sims.sort(); final mean = sims.isEmpty ? null : sims.reduce((x, y) => x + y) / sims.length, p10 = sims.isEmpty ? null : sims[math.max(0, (sims.length * 0.1).ceil() - 1)];
    return {'refEl': refEl, 'elLost': elLost, 'unkLost': uL, 'unkElLost': uLEl, 'unkFound': uF, 'unkFoundEl': uFEl, 'found': found, 'foundEl': foundEl, 'lost': lost, 'lostEl': lostEl, 'added': added, 'addedEl': addedEl, 'missed': missed, 'missedEl': missedEl, 'falseN': fN, 'falseEl': fEl,
      'markedF': mF, 'markedFEl': mFEl, 'markedN': mN, 'unmarked': unm, 'pairN': pa.length, 'pairChange': noM || pa.length < 2 ? null : pairChange(pa, pb), 'simN': sims.length, 'simMean': mean, 'simP10': p10};
  }

  /// Duplicate skipping simulated on the reference: groups of [minG] or more photos by [dupKeepers] (photos whose analysis failed are left out); every photo but
  /// the keeper (by sharpness and exposure) is skipped. Saved time = the skipped photos' quick pass, large image, detection and embedding (null when unknown).
  /// differ: groups whose keeper is not the product's (highest tech); worse: of those, the skip keeper has lower eyes or smile (an unknown value counts as
  /// lower than any measured one). peopleLose / peopleUnder3 (null without the reference's private file or model): people with 3 faces or more in the reference that lose faces / drop under 3 when the skipped photos' faces are removed.
  Map<String, dynamic> _dupSim(_Run ref, _Priv? pv, int minG) {
    final ok = [for (var i = 0; i < ref.ph.length; i++) if (!ref.af[i]) i], kp = dupKeepers([for (final i in ok) ref.ph[i]]);
    final gs = <int, List<int>>{}; for (var x = 0; x < ok.length; x++) { (gs[ok[kp[x]]] ??= []).add(ok[x]); }
    final skipped = <int>{}; var groups = 0, differ = 0, worse = 0; int? saved = 0, savedBig = 0;
    for (final e in gs.entries) {
      if (e.value.length < minG) continue; groups++;
      final k = e.key; for (final i in e.value) { if (i == k) continue; skipped.add(i); final s = ref.saved[i], sb = ref.savedBig[i]; saved = saved == null || s == null ? null : saved + s; savedBig = savedBig == null || sb == null ? null : savedBig + sb; }
      var prod = e.value.first; for (final i in e.value) { if (ref.tech[i] > ref.tech[prod] || (ref.tech[i] == ref.tech[prod] && i < prod)) prod = i; }
      if (prod != k) { differ++; if ((ref.ey[k] ?? -1) < (ref.ey[prod] ?? -1) || (ref.sm[k] ?? -1) < (ref.sm[prod] ?? -1)) worse++; }
    }
    var lose = 0, under = 0;
    final pk = pv != null && !ref.noModel;
    if (pk) {
      final all = <int, int>{}, gone = <int, int>{};
      for (var i = 0; i < pv.length; i++) { for (final f in pv[i].values) { if (f.p < 0) continue; all[f.p] = (all[f.p] ?? 0) + 1; if (skipped.contains(i)) gone[f.p] = (gone[f.p] ?? 0) + 1; } }
      for (final e in all.entries) { if (e.value < kMinFaces) continue; final g = gone[e.key] ?? 0; if (g > 0) lose++; if (e.value - g < kMinFaces) under++; }
    }
    return {'groups': groups, 'skipped': skipped.length, 'savedMs': saved, 'savedBigMs': savedBig, 'differ': differ, 'worse': worse, 'peopleLose': pk ? lose : null, 'peopleUnder3': pk ? under : null};
  }
}
