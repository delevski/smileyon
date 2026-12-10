// On-device scan cache (pure Dart: no Flutter, no plugins) and the delta scan planner.
import 'dart:convert';
import 'dart:io';

const int kAnalysisVersion = 3;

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
  const ShotRec({required this.m, required this.sharp, required this.expo, required this.faces, required this.hash, this.smile, this.eyes, this.faceArea = 0, this.fb});

  Map<String, dynamic> toJson() => {'m': m, 'sh': sharp, 'ex': expo, 'f': faces, 'h': hash, 'sm': smile, 'ey': eyes, 'fa': faceArea, 'fb': fb};

  static ShotRec fromJson(Map j) {
    final fb = j['fb'];
    return ShotRec(m: (j['m'] as num).toInt(), sharp: (j['sh'] as num).toInt(), expo: (j['ex'] as num).toInt(), faces: (j['f'] as num).toInt(), hash: (j['h'] as num).toInt(),
        smile: (j['sm'] as num?)?.toDouble(), eyes: (j['ey'] as num?)?.toDouble(), faceArea: (j['fa'] as num?)?.toDouble() ?? 0,
        fb: fb is List ? fb.map((e) => (e as num).toDouble()).toList() : null);
  }
}

class RankRec {
  final String p; // prompt key
  final int score, faces;
  final int? smile, eyes;
  final String scene, caption, reason;
  final Map<String, int> match;
  RankRec({required this.p, required this.score, required this.faces, this.smile, this.eyes, this.scene = '', this.caption = '', this.reason = '', Map<String, int>? match}) : match = match ?? {};

  Map<String, dynamic> toJson() => {'p': p, 's': score, 'f': faces, 'sm': smile, 'ey': eyes, 'sc': scene, 'c': caption, 'r': reason, 'mt': match};

  static RankRec fromJson(Map j) => RankRec(p: j['p'] as String, score: (j['s'] as num).toInt(), faces: (j['f'] as num).toInt(), smile: (j['sm'] as num?)?.toInt(), eyes: (j['ey'] as num?)?.toInt(),
      scene: (j['sc'] as String?) ?? '', caption: (j['c'] as String?) ?? '', reason: (j['r'] as String?) ?? '',
      match: {for (final e in ((j['mt'] as Map?) ?? const {}).entries) e.key as String: (e.value as num).toInt()});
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

class LastRun {
  final List<int> years;
  final String? person;
  final Map<int, List<LastPick>> picks;
  LastRun(this.years, this.person, this.picks);

  /// Drops picks whose id is gone; null when no pick is left. [years] stays whole: a year that got no picks (the agent was out of quota) is still part of the run.
  LastRun? filter(Set<String> liveIds) {
    final np = <int, List<LastPick>>{};
    for (final y in years) {
      final l = (picks[y] ?? const <LastPick>[]).where((p) => liveIds.contains(p.id)).toList();
      if (l.isNotEmpty) np[y] = l;
    }
    if (np.isEmpty) return null;
    return LastRun([...years], person, np);
  }

  Map<String, dynamic> toJson() => {'years': years, 'person': person, 'picks': {for (final e in picks.entries) '${e.key}': [for (final p in e.value) {'id': p.id, 'obj': p.obj, if (p.at != null) 'at': p.at}]}};

  static LastRun fromJson(Map j) => LastRun((j['years'] as List).map((e) => (e as num).toInt()).toList(), j['person'] as String?,
      {for (final e in (j['picks'] as Map).entries) int.parse(e.key as String): [for (final p in (e.value as List)) LastPick((p as Map)['id'] as String, p['obj'] as String?, (p['at'] as num?)?.toInt())]});
}

class ScanCache {
  ScanCache(this.path);
  final String path;
  int since = 0; // seconds: when the last scan finished ("t" in the file). Written and kept, but no longer decides what is new (that is yearSince in main.dart).
  LastRun? last;
  final Map<String, ShotRec> _shots = {};
  final Map<String, RankRec> _ranks = {};

  int get shotCount => _shots.length;

  void _reset() { _shots.clear(); _ranks.clear(); since = 0; last = null; }

  Future<void> load() async {
    _reset();
    try {
      final f = File(path);
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map || j['v'] != 1) return;
      final shots = <String, ShotRec>{}, ranks = <String, RankRec>{};
      if (j['an'] == kAnalysisVersion) {
        for (final e in ((j['shots'] as Map?) ?? const {}).entries) { shots[e.key as String] = ShotRec.fromJson(e.value as Map); }
      }
      for (final e in ((j['ranks'] as Map?) ?? const {}).entries) { ranks[e.key as String] = RankRec.fromJson(e.value as Map); }
      final lr = j['last'] is Map ? LastRun.fromJson(j['last'] as Map) : null;
      since = (j['t'] as num?)?.toInt() ?? 0;
      _shots.addAll(shots); _ranks.addAll(ranks); last = lr;
    } catch (_) { _reset(); }
  }

  Future<void> _pending = Future.value();

  /// Writes the current data (as it is when this write starts) to a temp file, then renames it over the cache file. Saves run one after the other, never overlapping on the temp file.
  Future<void> save() => _pending = _pending.then((_) => _write());

  Future<void> _write() async {
    try {
      final data = jsonEncode({'v': 1, 'an': kAnalysisVersion, 't': since, 'shots': {for (final e in _shots.entries) e.key: e.value.toJson()}, 'ranks': {for (final e in _ranks.entries) e.key: e.value.toJson()}, 'last': last?.toJson()});
      final tmp = File('$path.tmp');
      await tmp.writeAsString(data, flush: true);
      await tmp.rename(path);
    } catch (_) {}
  }

  /// Empties the cache and deletes the file, after any save already queued.
  Future<void> clear() {
    _reset();
    return _pending = _pending.then((_) async { try { final f = File(path); if (await f.exists()) await f.delete(); } catch (_) {} });
  }

  ShotRec? shot(String id, int modified) { final r = _shots[id]; return (r != null && r.m == modified) ? r : null; }
  /// Stores [r]. When it replaces a record with another modified time (the photo was edited), the photo's cached rank goes too.
  void putShot(String id, ShotRec r) { final old = _shots[id]; if (old != null && old.m != r.m) dropRank(id); _shots[id] = r; }
  void dropRank(String id) => _ranks.remove(id);

  RankRec? rank(String id, String promptKey) { final r = _ranks[id]; return (r != null && r.p == promptKey) ? r : null; }
  void putRank(String id, RankRec r) {
    final old = _ranks[id];
    if (old != null && old.p == r.p) { _ranks[id] = RankRec(p: r.p, score: r.score, faces: r.faces, smile: r.smile, eyes: r.eyes, scene: r.scene, caption: r.caption, reason: r.reason, match: {...old.match, ...r.match}); }
    else { _ranks[id] = r; }
  }

  void prune(Set<String> liveIds) {
    _shots.removeWhere((k, _) => !liveIds.contains(k));
    _ranks.removeWhere((k, _) => !liveIds.contains(k));
    last = last?.filter(liveIds);
  }
}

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

/// Indices of ids with no rank under promptKey, or (with a person) no match for that person.
List<int> missingRanks(List<String> ids, ScanCache c, String promptKey, String? person) {
  final out = <int>[];
  for (var i = 0; i < ids.length; i++) {
    final r = c.rank(ids[i], promptKey);
    if (r == null || (person != null && !r.match.containsKey(person))) out.add(i);
  }
  return out;
}
