// On-device scan cache (pure Dart: no Flutter, no plugins) and the delta scan planner.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

/// 4 (0.11.2): faces measured on the large detection image (kDetectPx in analyzer.dart) in accurate mode, and the detection outcome kept per photo.
const int kAnalysisVersion = 4;

/// FNV-1a 32-bit over the UTF-8 bytes, 8 hex chars. Stable across runs (unlike String.hashCode).
String shortKey(String s) {
  var h = 0x811c9dc5;
  for (final b in utf8.encode(s)) { h = ((h ^ b) * 0x01000193) & 0xffffffff; }
  return h.toRadixString(16).padLeft(8, '0');
}

class ShotRec {
  final int m, sharp, expo, faces, hash;
  final double? smile, eyes;
  final double faceArea;
  final List<double>? fb; // [l,t,r,b] normalised 0..1
  /// Face detection: [dw] x [dh] = pixels of the image it ran on (0 = unknown); [de] = short error text when it failed (null = it ran; then [faces] 0 means "no face found",
  /// with [de] it means "not measured"); [dn] = scans in a row in which it failed for this photo at this modified time (see [detRetry]).
  final int dw, dh, dn;
  final String? de;
  const ShotRec({required this.m, required this.sharp, required this.expo, required this.faces, required this.hash, this.smile, this.eyes, this.faceArea = 0, this.fb, this.dw = 0, this.dh = 0, this.de, this.dn = 0});

  Map<String, dynamic> toJson() => {'m': m, 'sh': sharp, 'ex': expo, 'f': faces, 'h': hash, 'sm': smile, 'ey': eyes, 'fa': faceArea, 'fb': fb, 'dw': dw, 'dh': dh, if (de != null) 'de': de, if (dn > 0) 'dn': dn};

  static ShotRec fromJson(Map j) {
    final fb = j['fb'];
    return ShotRec(m: (j['m'] as num).toInt(), sharp: (j['sh'] as num).toInt(), expo: (j['ex'] as num).toInt(), faces: (j['f'] as num).toInt(), hash: (j['h'] as num).toInt(),
        smile: (j['sm'] as num?)?.toDouble(), eyes: (j['ey'] as num?)?.toDouble(), faceArea: (j['fa'] as num?)?.toDouble() ?? 0,
        fb: fb is List ? fb.map((e) => (e as num).toDouble()).toList() : null, dw: (j['dw'] as num?)?.toInt() ?? 0, dh: (j['dh'] as num?)?.toInt() ?? 0, de: j['de'] as String?, dn: (j['dn'] as num?)?.toInt() ?? 0);
  }
}

class RankRec {
  final String p; // prompt key
  final int score, faces;
  final int? smile, eyes;
  final String scene, caption, reason;
  RankRec({required this.p, required this.score, required this.faces, this.smile, this.eyes, this.scene = '', this.caption = '', this.reason = ''});

  Map<String, dynamic> toJson() => {'p': p, 's': score, 'f': faces, 'sm': smile, 'ey': eyes, 'sc': scene, 'c': caption, 'r': reason};

  /// Files from 0.10 may carry "mt" (match scores for a single person): ignored.
  static RankRec fromJson(Map j) => RankRec(p: j['p'] as String, score: (j['s'] as num).toInt(), faces: (j['f'] as num).toInt(), smile: (j['sm'] as num?)?.toInt(), eyes: (j['ey'] as num?)?.toInt(),
      scene: (j['sc'] as String?) ?? '', caption: (j['c'] as String?) ?? '', reason: (j['r'] as String?) ?? '');
}

class LastPick {
  final String id;
  String? obj;
  int? at; // seconds: when obj was uploaded. Null in files written before it existed (then obj counts as expired).
  LastPick(this.id, [this.obj, this.at]);
}

/// Days an uploaded original is trusted to still be in the bucket (the bucket deletes it after 14).
const int kObjDays = 13;

/// [obj] when it was uploaded at [at] less than [kObjDays] days before [now] (seconds); null when it is missing, has no time, or is older.
String? liveObj(String? obj, int? at, int now) => (obj != null && at != null && now - at < kObjDays * 86400) ? obj : null;

/// The last picks. [filtered]: they were ranked from a chosen set of people ("f" in the file, written only when true; files without it, from 0.11.0 and older, load as not filtered).
/// Files from 0.10 may carry "person" (the single marked person): ignored, so such picks come back unfiltered.
class LastRun {
  final List<int> years;
  final Map<int, List<LastPick>> picks;
  final bool filtered;
  LastRun(this.years, this.picks, {this.filtered = false});

  /// Drops picks whose id is gone; null when no pick is left. [years] stays whole: a year that got no picks (the agent was out of quota) is still part of the run.
  LastRun? filter(Set<String> liveIds) {
    final np = <int, List<LastPick>>{};
    for (final y in years) {
      final l = (picks[y] ?? const <LastPick>[]).where((p) => liveIds.contains(p.id)).toList();
      if (l.isNotEmpty) np[y] = l;
    }
    if (np.isEmpty) return null;
    return LastRun([...years], np, filtered: filtered);
  }

  Map<String, dynamic> toJson() => {'years': years, if (filtered) 'f': true, 'picks': {for (final e in picks.entries) '${e.key}': [for (final p in e.value) {'id': p.id, 'obj': p.obj, if (p.at != null) 'at': p.at}]}};

  static LastRun fromJson(Map j) => LastRun((j['years'] as List).map((e) => (e as num).toInt()).toList(),
      {for (final e in (j['picks'] as Map).entries) int.parse(e.key as String): [for (final p in (e.value as List)) LastPick((p as Map)['id'] as String, p['obj'] as String?, (p['at'] as num?)?.toInt())]}, filtered: j['f'] == true);
}

class ScanCache {
  ScanCache(this.path);
  final String path;
  int since = 0; // seconds: when the last scan finished ("t" in the file). Written and kept, but no longer decides what is new (that is yearSince in main.dart).
  LastRun? last;
  /// Size of the last prune drop the safety net blocked ("pb" in the file; 0 = none). [pruneBlockedAtLoad] is the value read at load, i.e. from an earlier app start (see [pruneCheck]).
  int pruneBlocked = 0, pruneBlockedAtLoad = 0;
  final Map<String, ShotRec> _shots = {};
  final Map<String, RankRec> _ranks = {};
  final Map<String, (int, int)> _fails = {}; // id -> (modified seconds, failed scans): photos whose analysis failed ("fails" in the file, [m, n])

  int get shotCount => _shots.length;
  /// Ids of the photos with an analysis record (for the prune guard, see [pruneTooMuch]).
  Iterable<String> get shotIds => _shots.keys;

  void _reset() { _shots.clear(); _ranks.clear(); _fails.clear(); since = 0; last = null; pruneBlocked = 0; pruneBlockedAtLoad = 0; }

  Future<void> load() async {
    _reset();
    try {
      final f = File(path);
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map || j['v'] != 1) return;
      final shots = <String, ShotRec>{}, ranks = <String, RankRec>{}, fails = <String, (int, int)>{};
      if (j['an'] == kAnalysisVersion) {
        for (final e in ((j['shots'] as Map?) ?? const {}).entries) { shots[e.key as String] = ShotRec.fromJson(e.value as Map); }
        for (final e in ((j['fails'] as Map?) ?? const {}).entries) { final l = e.value as List; fails[e.key as String] = ((l[0] as num).toInt(), (l[1] as num).toInt()); } // absent in 0.10 and 0.11.0 files
      }
      for (final e in ((j['ranks'] as Map?) ?? const {}).entries) { ranks[e.key as String] = RankRec.fromJson(e.value as Map); }
      final lr = j['last'] is Map ? LastRun.fromJson(j['last'] as Map) : null;
      since = (j['t'] as num?)?.toInt() ?? 0; pruneBlocked = pruneBlockedAtLoad = (j['pb'] as num?)?.toInt() ?? 0;
      _shots.addAll(shots); _ranks.addAll(ranks); _fails.addAll(fails); last = lr;
    } catch (_) { _reset(); }
  }

  Future<void> _pending = Future.value();

  /// Writes the current data (as it is when this write starts) to a temp file, then renames it over the cache file. Saves run one after the other, never overlapping on the temp file.
  Future<void> save() => _pending = _pending.then((_) => _write());
  /// The writes queued so far (tests await it before reading the file).
  Future<void> get pending => _pending;

  /// Encoding and file write run in another isolate: with 20,000 records the encoding alone took 99-150 ms on the development Mac (test in cache_test.dart), more on a phone,
  /// and a save runs every 20 s of a scan. The isolate gets copies taken now (the records are immutable; the maps and the last run are copied), so later changes do not reach this write.
  Future<void> _write() async {
    try {
      final shots = Map.of(_shots), ranks = Map.of(_ranks), fails = Map.of(_fails), t = since, pb = pruneBlocked, last = this.last?.toJson(), p = path;
      await Isolate.run(() {
        final data = jsonEncode({'v': 1, 'an': kAnalysisVersion, 't': t, 'shots': {for (final e in shots.entries) e.key: e.value.toJson()}, 'ranks': {for (final e in ranks.entries) e.key: e.value.toJson()}, 'fails': {for (final e in fails.entries) e.key: [e.value.$1, e.value.$2]}, if (pb > 0) 'pb': pb, 'last': last});
        final tmp = File('$p.tmp'); tmp.writeAsStringSync(data, flush: true); tmp.renameSync(p);
      });
    } catch (_) {}
  }

  /// Empties the cache and deletes the file, after any save already queued.
  Future<void> clear() {
    _reset();
    return _pending = _pending.then((_) async { try { final f = File(path); if (await f.exists()) await f.delete(); } catch (_) {} });
  }

  ShotRec? shot(String id, int modified) { final r = _shots[id]; return (r != null && r.m == modified) ? r : null; }
  /// Stores [r]. When it replaces a record with another modified time (the photo was edited), the photo's cached rank goes too.
  /// A failure record of the photo goes too (it was analysed after all).
  void putShot(String id, ShotRec r) { final old = _shots[id]; if (old != null && old.m != r.m) dropRank(id); _shots[id] = r; _fails.remove(id); }

  /// Scans in which the analysis of this photo (at this modified time) failed; 0 when none, or when the photo changed since.
  int fails(String id, int modified) { final f = _fails[id]; return f != null && f.$1 == modified ? f.$2 : 0; }
  /// One more failed scan of the photo (a changed photo starts again from 1).
  void putFail(String id, int modified) => _fails[id] = (modified, fails(id, modified) + 1);
  /// After [kFailTries] failed scans the photo is not tried again (it counts as scanned) until it changes, a full rescan or an analysis-version change.
  bool gaveUp(String id, int modified) => fails(id, modified) >= kFailTries;
  void dropRank(String id) => _ranks.remove(id);

  RankRec? rank(String id, String promptKey) { final r = _ranks[id]; return (r != null && r.p == promptKey) ? r : null; }
  void putRank(String id, RankRec r) => _ranks[id] = r;

  void prune(Set<String> liveIds) {
    _shots.removeWhere((k, _) => !liveIds.contains(k));
    _ranks.removeWhere((k, _) => !liveIds.contains(k));
    _fails.removeWhere((k, _) => !liveIds.contains(k));
    last = last?.filter(liveIds);
  }
}

/// Failed scans after which a photo whose analysis keeps failing is given up: the scan where it first failed plus 2 later scans.
const int kFailTries = 3;

/// Face detection failed for a photo ([err] set) in [fails] scans so far: it is analysed again in a later session while [fails] < [kFailTries]
/// ([detRetry]); after that it counts as scanned ([detGaveUp]) until it changes, a full rescan or an analysis-version change. Counted in every
/// scan that stored the photo's record, also when detection failed for every photo (a device where it never works must not be rescanned forever).
bool detRetry(String? err, int fails) => err != null && fails < kFailTries;
bool detGaveUp(String? err, int fails) => err != null && fails >= kFailTries;
/// Failed scans of detection after this one: 0 when it ran ([err] null), otherwise one more than the photo's earlier record [prev] holds.
int detFailCount(ShotRec? prev, String? err) => err == null ? 0 : (prev?.de != null ? prev!.dn : 0) + 1;

/// Prune guard over [cached] ids against [live]: [gone] = how many would be dropped; not [ok] when that is more than half of them and more than 50
/// (a listing that suddenly lacks most known photos, such as limited access reported as full or a broken listing, must not wipe the stores),
/// unless an earlier app start already saw a blocked drop of [blockedBefore] (> 0) and this one is the same size or larger: then the photos are really gone.
({bool ok, int gone}) pruneCheck(Iterable<String> cached, Set<String> live, {int blockedBefore = 0}) {
  var n = 0, d = 0;
  for (final k in cached) { n++; if (!live.contains(k)) d++; }
  return (ok: !(d > 50 && d * 2 > n) || (blockedBefore > 0 && d >= blockedBefore), gone: d);
}
bool pruneTooMuch(Iterable<String> cached, Set<String> live) => !pruneCheck(cached, live).ok;

/// Failure records of a scan are kept only when at least one photo of that scan was analysed: a scan where everything failed points at the
/// analyser (thumbnail service down, memory pressure), not at the photos, so it must not count towards giving them up.
bool keepFailures(int analysedOk) => analysedOk > 0;

typedef PhotoRef = ({String id, int created}); // created = seconds the photo entered the gallery

/// Ids to analyse for one year: new photos (newest first, up to newCap) then a uniform sample of the rest.
List<String> planScan({required List<PhotoRef> year, required Set<String> analyzed, required int since, required int perYear, int newCap = 500}) {
  final todo = year.where((p) => !analyzed.contains(p.id)).toList();
  final fresh = since > 0 ? (todo.where((p) => p.created > since).toList()..sort((a, b) => b.created.compareTo(a.created))).take(newCap).toList() : <PhotoRef>[];
  final taken = {for (final p in fresh) p.id};
  final rest = todo.where((p) => !taken.contains(p.id)).toList();
  final n = rest.length;
  final sample = n <= perYear ? rest : [for (var i = 0; i < perYear; i++) rest[i * n ~/ perYear]];
  return [...fresh.map((p) => p.id), ...sample.map((p) => p.id)];
}

int countNew({required List<PhotoRef> photos, required Set<String> analyzed, required int since}) =>
    since == 0 ? 0 : photos.where((p) => p.created > since && !analyzed.contains(p.id)).length;

/// The scan the customer asked for. m: 'all' | 'years'. y: years. f: people filter on at start. ids: planned ids ('years' only).
/// n: photos planned at start. d: photos of the job finished (analysed or failed). st: 'run' | 'pause'. t: start, seconds.
class ScanJob {
  String m; List<int> y; bool f; List<String> ids; int n; int d; String st; int t;
  ScanJob({required this.m, required this.y, required this.f, List<String>? ids, required this.n, this.d = 0, this.st = 'run', required this.t}) : ids = ids ?? [];
  Map<String, dynamic> toJson() => {'m': m, 'y': y, 'f': f, 'ids': ids, 'n': n, 'd': d, 'st': st, 't': t};
  /// null for anything that is not a well-formed job (not a map, unknown m, wrong types, negative n or d).
  static ScanJob? fromJson(Object? o) {
    try {
      if (o is! Map) return null;
      final m = o['m'], y = o['y'], f = o['f'], ids = o['ids'], n = o['n'], d = o['d'], st = o['st'], t = o['t'];
      if ((m != 'all' && m != 'years') || y is! List || f is! bool || n is! int || n < 0 || d is! int || d < 0 || (st != 'run' && st != 'pause') || t is! int) return null;
      if (ids != null && ids is! List) return null;
      if (y.any((e) => e is! int) || (ids != null && (ids as List).any((e) => e is! String))) return null;
      return ScanJob(m: m as String, y: [for (final e in y) e as int], f: f, ids: ids == null ? null : [for (final e in ids as List) e as String], n: n, d: d, st: st as String, t: t);
    } catch (_) { return null; }
  }
}

/// scan_job.json: temp file then rename, writes one after the other (as ScanCache.save). Nothing here throws.
class ScanJobFile {
  ScanJobFile(this.path); final String path;
  Future<void> _pending = Future.value();
  Future<ScanJob?> load() async { try { return ScanJob.fromJson(jsonDecode(await File(path).readAsString())); } catch (_) { return null; } }
  Future<void> save(ScanJob j) {
    final data = jsonEncode(j.toJson());
    return _pending = _pending.then((_) async { try { final tmp = File('$path.tmp'); await tmp.writeAsString(data, flush: true); await tmp.rename(path); } catch (_) {} });
  }
  /// The writes queued so far (tests await it before reading the file).
  Future<void> get pending => _pending;
  Future<void> clear() => _pending = _pending.then((_) async { try { final f = File(path); if (await f.exists()) await f.delete(); } catch (_) {} });
}

typedef JobPhoto = ({String id, int year, int created});
/// Ids still to analyse. 'all': every gallery photo not scanned, newest first. 'years': the job's ids that are in the gallery and not scanned, in the job's order.
List<String> jobTodo(ScanJob j, {required List<JobPhoto> gallery, required Set<String> scanned}) {
  if (j.m == 'all') { final l = gallery.where((p) => !scanned.contains(p.id)).toList()..sort((a, b) => b.created.compareTo(a.created)); return [for (final p in l) p.id]; }
  final inG = {for (final p in gallery) p.id};
  return [for (final id in j.ids) if (inG.contains(id) && !scanned.contains(id)) id];
}

/// Cache and job are saved when 20 seconds passed since the last save.
bool saveDue(int nowMs, int lastMs) => nowMs - lastMs >= 20000;

/// Indices of ids with no rank under promptKey.
List<int> missingRanks(List<String> ids, ScanCache c, String promptKey) => [for (var i = 0; i < ids.length; i++) if (c.rank(ids[i], promptKey) == null) i];
