// People: faces grouped by their embeddings, the user's choice of people, and the faces.json store (pure Dart: no Flutter, no plugins).
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

/// Assign threshold per sensitivity: 0 separates more, 1 normal, 2 joins more. Opening values.
const List<double> kSensAssign = [0.60, 0.52, 0.45];
/// The merge threshold is the assign threshold plus this.
const double kMergeGap = 0.08;
/// A person is shown from this many faces.
const int kMinFaces = 3;
/// Face keys kept per chosen or hidden person (its best faces at that moment).
const int kKeepKeys = 3;
const int _dim = 128;

/// round(v*127), clamped to [-127, 127].
Int8List quantize(Float32List unit) => Int8List.fromList([for (final v in unit) (v * 127).round().clamp(-127, 127)]);

/// Cosine similarity of two quantised vectors; 0 when either is all zeros.
double sim(Int8List a, Int8List b) {
  var d = 0, na = 0, nb = 0;
  for (var i = 0; i < min(a.length, b.length); i++) { d += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i]; }
  return na == 0 || nb == 0 ? 0 : d / sqrt(na.toDouble() * nb);
}

String faceKey(String assetId, int index) => '$assetId#$index';

class FaceRec {
  final List<double> b; // [l,t,r,b] normalised 0..1
  final Int8List e; // quantised embedding
  final double? smile, eyes;
  final double q; // quality: box width * sharpness
  int p; // person id, -1 when unassigned
  FaceRec({required this.b, required this.e, this.smile, this.eyes, required this.q, this.p = -1});
}

class Person {
  final int id, faces, photos;
  final String cover; // face key of the best-quality face
  final bool chosen, hidden;
  const Person({required this.id, required this.faces, required this.photos, required this.cover, required this.chosen, required this.hidden});
}

Float64List _unit(Int8List e) {
  final v = Float64List(_dim);
  var s = 0.0;
  for (var i = 0; i < min(_dim, e.length); i++) { v[i] = e[i].toDouble(); s += v[i] * v[i]; }
  if (s > 0) { final n = sqrt(s); for (var i = 0; i < _dim; i++) { v[i] /= n; } }
  return v;
}

double _dot(Float64List a, Float64List b) { var d = 0.0; for (var i = 0; i < _dim; i++) { d += a[i] * b[i]; } return d; }

/// One person while clustering. The centroid is sum / len (the mean of its unit face vectors, renormalised), kept in floating point.
class _Group {
  _Group(this.id);
  final int id;
  final Float64List sum = Float64List(_dim);
  double len = 0;
  final Set<String> keys = {};
  final Map<String, int> photos = {}; // asset id -> faces of this person in it
  String? cover; double coverQ = 0; bool coverStale = false;
  void norm() => len = sqrt(_dot(sum, sum));
}

class People {
  int sens = 1;
  bool on = false;
  final Map<String, List<FaceRec>> _faces = {};
  final Map<int, _Group> _groups = {};
  int _next = 0;
  final Set<String> _chosen = {}, _hidden = {};
  final List<List<String>> _merges = [];

  double get _assign => kSensAssign[sens.clamp(0, kSensAssign.length - 1)];

  /// An entry exists for the photo, even an empty one (no usable face).
  bool has(String assetId) => _faces.containsKey(assetId);
  /// Asset ids with an entry (for the prune guard).
  Iterable<String> get photoIds => _faces.keys;

  FaceRec? _face(String key) {
    final i = key.lastIndexOf('#');
    if (i < 0) return null;
    final l = _faces[key.substring(0, i)], n = int.tryParse(key.substring(i + 1));
    return l == null || n == null || n < 0 || n >= l.length ? null : l[n];
  }

  int _personOf(String key) { final f = _face(key); return f != null && _groups.containsKey(f.p) ? f.p : -1; }

  static String _asset(String key) => key.substring(0, max(0, key.lastIndexOf('#')));

  /// Records the photo's faces (replacing an earlier entry) and assigns each to the closest person, or opens a new one.
  /// A face whose embedding is not 128 long is skipped; the index in a face key is the position among the kept faces, so the
  /// same analysis gives the same keys. Re-adding keeps chosen, hidden and merge keys: with the same model they name the same faces,
  /// and a key past the end of a shorter list simply points at nothing.
  void add(String assetId, List<FaceRec> recs) {
    if (_faces.containsKey(assetId)) _drop(assetId);
    final l = [for (final f in recs) if (f.e.length == _dim) _clean(f)];
    _faces[assetId] = l;
    for (var i = 0; i < l.length; i++) { _place(assetId, i, l[i]); }
  }

  /// Non-finite numbers would make jsonEncode throw: box and q become 0, smile and eyes become unknown.
  static FaceRec _clean(FaceRec f) {
    bool ok(double? x) => x == null || x.isFinite;
    if (ok(f.q) && ok(f.smile) && ok(f.eyes) && f.b.every((x) => x.isFinite)) return f;
    return FaceRec(b: [for (final x in f.b) x.isFinite ? x : 0.0], e: f.e, smile: ok(f.smile) ? f.smile : null, eyes: ok(f.eyes) ? f.eyes : null, q: f.q.isFinite ? f.q : 0, p: f.p);
  }

  /// Stores a user merge pair once, in either order.
  void _addMerge(String a, String b) {
    if (a == b || _merges.any((m) => (m[0] == a && m[1] == b) || (m[0] == b && m[1] == a))) return;
    _merges.add([a, b]);
  }

  void _place(String a, int i, FaceRec f) {
    final v = _unit(f.e);
    _Group? best; var bs = -2.0;
    for (final g in _groups.values) {
      if (g.len == 0) continue;
      final s = _dot(g.sum, v) / g.len;
      if (s > bs) { bs = s; best = g; }
    }
    _join(best != null && bs >= _assign ? best : _open(), a, i, f, v);
  }

  _Group _open() { final g = _Group(_next++); _groups[g.id] = g; return g; }

  void _join(_Group g, String a, int i, FaceRec f, Float64List v) {
    f.p = g.id;
    for (var k = 0; k < _dim; k++) { g.sum[k] += v[k]; }
    g.norm();
    final key = faceKey(a, i);
    g.keys.add(key);
    g.photos[a] = (g.photos[a] ?? 0) + 1;
    if (!g.coverStale && (g.cover == null || f.q > g.coverQ)) { g.cover = key; g.coverQ = f.q; }
  }

  /// Removes the photo's faces from their people (people left without faces disappear) and drops the entry.
  void _drop(String a) {
    final l = _faces.remove(a) ?? const <FaceRec>[];
    for (var i = 0; i < l.length; i++) {
      final f = l[i], g = _groups[f.p];
      f.p = -1;
      if (g == null) continue;
      final key = faceKey(a, i);
      g.keys.remove(key);
      if (g.keys.isEmpty) { _groups.remove(g.id); continue; }
      final v = _unit(f.e);
      for (var k = 0; k < _dim; k++) { g.sum[k] -= v[k]; }
      g.norm();
      final n = (g.photos[a] ?? 1) - 1;
      if (n > 0) { g.photos[a] = n; } else { g.photos.remove(a); }
      if (g.cover == key) g.coverStale = true;
    }
  }

  /// Drops chosen, hidden and merge keys whose photo is [gone].
  void _forget(bool Function(String asset) gone) {
    _chosen.removeWhere((k) => gone(_asset(k)));
    _hidden.removeWhere((k) => gone(_asset(k)));
    _merges.removeWhere((m) => m.any((k) => gone(_asset(k))));
  }

  static int _bigFirst(_Group a, _Group b) { final c = b.keys.length.compareTo(a.keys.length); return c != 0 ? c : a.id.compareTo(b.id); }

  void _absorb(_Group into, _Group from) {
    for (var k = 0; k < _dim; k++) { into.sum[k] += from.sum[k]; }
    into.norm();
    for (final key in from.keys) { _face(key)?.p = into.id; }
    into.keys.addAll(from.keys);
    for (final e in from.photos.entries) { into.photos[e.key] = (into.photos[e.key] ?? 0) + e.value; }
    if (into.coverStale || from.coverStale) { into.coverStale = true; }
    else if (from.cover != null && (into.cover == null || from.coverQ > into.coverQ)) { into.cover = from.cover; into.coverQ = from.coverQ; }
    _groups.remove(from.id);
  }

  /// Merges people whose centroids are at least the merge threshold apart (larger absorbs smaller), then applies the user's merges.
  void finish() {
    final thr = _assign + kMergeGap;
    final kept = <_Group>[];
    for (final g in _groups.values.toList()..sort(_bigFirst)) {
      _Group? best; var bs = -2.0;
      for (final k in kept) {
        if (k.len == 0 || g.len == 0) continue;
        final s = _dot(k.sum, g.sum) / (k.len * g.len);
        if (s > bs) { bs = s; best = k; }
      }
      if (best != null && bs >= thr) { _absorb(best, g); } else { kept.add(g); }
    }
    for (final m in _merges) {
      final a = _groups[_personOf(m[0])], b = _groups[_personOf(m[1])];
      if (a == null || b == null || a == b) continue;
      if (_bigFirst(a, b) <= 0) { _absorb(a, b); } else { _absorb(b, a); }
    }
  }

  /// Clusters every stored face again from scratch, in a stable order (asset id, then index), then [finish]. Ids may change.
  void recluster() {
    _groups.clear(); _next = 0;
    for (final l in _faces.values) { for (final f in l) { f.p = -1; } }
    for (final a in _faces.keys.toList()..sort()) {
      final l = _faces[a]!;
      for (var i = 0; i < l.length; i++) { _place(a, i, l[i]); }
    }
    finish();
  }

  String _coverOf(_Group g) {
    if (g.coverStale || g.cover == null) {
      String? best; var bq = double.negativeInfinity;
      for (final k in g.keys) { final q = _face(k)?.q ?? double.negativeInfinity; if (best == null || q > bq) { best = k; bq = q; } }
      g.cover = best; g.coverQ = bq; g.coverStale = false;
    }
    return g.cover!;
  }

  /// Up to [kKeepKeys] face keys of the person, best quality first.
  List<String> _bestKeys(_Group g) {
    final ks = [...g.keys]..sort((a, b) { final c = (_face(b)?.q ?? 0).compareTo(_face(a)?.q ?? 0); return c != 0 ? c : a.compareTo(b); });
    return ks.take(kKeepKeys).toList();
  }

  /// People whose faces include a chosen key and who are big enough to be shown ([kMinFaces] faces). A merged chosen+unchosen person is chosen.
  /// The stored keys of a person that shrank below [kMinFaces] stay, so the person is chosen again when it grows back.
  Set<int> chosenIds() => {for (final k in _chosen) _personOf(k)}..removeWhere((id) => (_groups[id]?.keys.length ?? 0) < kMinFaces);

  /// People whose faces include a hidden key and no chosen key (chosen wins).
  Set<int> _hiddenIds(Set<int> chosen) => {for (final k in _hidden) _personOf(k)}..remove(-1)..removeAll(chosen);

  /// People with at least [kMinFaces] faces: the non-hidden ones, or with [hidden] the hidden ones. Most photos first, then id.
  List<Person> shown({bool hidden = false}) {
    final ch = chosenIds(), hd = _hiddenIds(ch);
    return [
      for (final g in _groups.values)
        if (g.keys.length >= kMinFaces && hd.contains(g.id) == hidden)
          Person(id: g.id, faces: g.keys.length, photos: g.photos.length, cover: _coverOf(g), chosen: ch.contains(g.id), hidden: hd.contains(g.id)),
    ]..sort((a, b) { final c = b.photos.compareTo(a.photos); return c != 0 ? c : a.id.compareTo(b.id); });
  }

  /// Replaces the chosen set with these people (stored as their best face keys).
  void choose(Set<int> ids) { _chosen..clear()..addAll([for (final id in ids) if (_groups[id] != null) ..._bestKeys(_groups[id]!)]); }

  /// Hides these people; they also leave the chosen set.
  void hide(Set<int> ids) {
    _hidden.addAll([for (final id in ids) if (_groups[id] != null) ..._bestKeys(_groups[id]!)]);
    _chosen.removeWhere((k) => ids.contains(_personOf(k)));
  }

  void unhideAll() => _hidden.clear();

  /// Joins these people into the one with the most faces, stored as one key pair per merged person, then [finish].
  void merge(Set<int> ids) {
    final gs = [for (final id in ids) if (_groups[id] != null) _groups[id]!]..sort(_bigFirst);
    if (gs.length < 2) return;
    final to = _bestKeys(gs.first).first;
    for (final g in gs.skip(1)) { _addMerge(_bestKeys(g).first, to); }
    finish();
  }

  /// The face behind a face key (for example a person's cover), or null.
  FaceRec? face(String key) => _face(key);

  Set<int> peopleIn(String assetId) => {for (final f in _faces[assetId] ?? const <FaceRec>[]) if (_groups.containsKey(f.p)) f.p};

  List<FaceRec> chosenFacesIn(String assetId) {
    final l = _faces[assetId];
    if (l == null) return const [];
    final ch = chosenIds();
    return [for (final f in l) if (ch.contains(f.p)) f];
  }

  Set<String> photosOf(int id) => _groups[id]?.photos.keys.toSet() ?? <String>{};

  /// Drops photos not in [liveIds], with their faces and stored keys. Person ids stay.
  void prune(Set<String> liveIds) {
    final gone = _faces.keys.where((a) => !liveIds.contains(a)).toList();
    if (gone.isEmpty) return;
    for (final a in gone) { _drop(a); }
    _forget((a) => !liveIds.contains(a));
  }

  Map<String, dynamic> toJson(String modelId) => {
        'v': 1, 'model': modelId, 'sens': sens,
        'faces': {
          for (final e in _faces.entries)
            e.key: [for (final f in e.value) {'b': [...f.b], 'e': base64Encode(f.e.buffer.asUint8List(f.e.offsetInBytes, f.e.lengthInBytes)), 'sm': f.smile, 'ey': f.eyes, 'q': f.q, 'p': f.p}],
        },
        'hidden': [..._hidden], 'merges': [for (final m in _merges) [...m]], 'chosen': [..._chosen], 'on': on,
      };

  /// Rebuilds from [toJson] output. With another model id only sens and on are kept. A bad face is skipped; a malformed map throws.
  static People fromJson(Map j, String modelId) {
    final p = People();
    if (j['v'] != 1) return p;
    p.sens = ((j['sens'] as num?)?.toInt() ?? 1).clamp(0, kSensAssign.length - 1);
    p.on = j['on'] == true;
    if (j['model'] != modelId) return p;
    // A face that does not parse (bad embedding size, bad field) is skipped alone. Later faces of that photo move down one
    // index, so its stored keys are renumbered the same way (old index -> new index) and keys of skipped faces dropped.
    final renum = <String, List<int?>>{};
    for (final e in ((j['faces'] as Map?) ?? const {}).entries) {
      final a = e.key as String, l = <FaceRec>[], idx = <int?>[];
      for (final m in e.value as List) {
        FaceRec? f;
        try {
          m as Map;
          f = _clean(FaceRec(b: [for (final x in m['b'] as List) (x as num).toDouble()], e: _bytes(m['e'] as String), smile: (m['sm'] as num?)?.toDouble(), eyes: (m['ey'] as num?)?.toDouble(),
              q: (m['q'] as num).toDouble(), p: (m['p'] as num?)?.toInt() ?? -1));
        } catch (_) {}
        idx.add(f == null ? null : l.length);
        if (f != null) l.add(f);
      }
      p._faces[a] = l;
      if (l.length != idx.length) renum[a] = idx;
    }
    String? key(String k) {
      final a = _asset(k), r = renum[a];
      if (r == null) return k;
      final i = int.tryParse(k.substring(a.length + 1)), n = i == null || i < 0 || i >= r.length ? null : r[i];
      return n == null ? null : faceKey(a, n);
    }
    final loose = <(String, int)>[];
    for (final e in p._faces.entries) {
      for (var i = 0; i < e.value.length; i++) {
        final f = e.value[i];
        if (f.p < 0) { loose.add((e.key, i)); continue; }
        p._join(p._groups.putIfAbsent(f.p, () => _Group(f.p)), e.key, i, f, _unit(f.e));
        p._next = max(p._next, f.p + 1);
      }
    }
    for (final (a, i) in loose) { p._place(a, i, p._faces[a]![i]); }
    p._chosen.addAll((j['chosen'] as List? ?? const []).cast<String>().map(key).whereType<String>());
    p._hidden.addAll((j['hidden'] as List? ?? const []).cast<String>().map(key).whereType<String>());
    for (final m in (j['merges'] as List? ?? const [])) {
      final l = (m as List).cast<String>();
      if (l.length != 2) continue;
      final a = key(l[0]), b = key(l[1]);
      if (a != null && b != null) p._addMerge(a, b);
    }
    return p;
  }

  static Int8List _bytes(String s) {
    final u = base64Decode(s);
    if (u.length != _dim) throw const FormatException('embedding size');
    return Int8List.fromList(u.buffer.asInt8List(u.offsetInBytes, u.length));
  }
}

// Top-level so the isolate closures capture only plain data, never the store.
People _readPeople(String path, String modelId) {
  final f = File(path);
  if (!f.existsSync()) return People();
  final j = jsonDecode(f.readAsStringSync());
  return j is Map ? People.fromJson(j, modelId) : People();
}

Future<People> _readOff(String path, String modelId) => Isolate.run(() => _readPeople(path, modelId));

Future<void> _writeOff(String path, Map<String, dynamic> data) => Isolate.run(() {
      final tmp = File('$path.tmp');
      tmp.writeAsStringSync(jsonEncode(data), flush: true);
      tmp.renameSync(path);
    });

/// faces.json: People on disk. Load and save never throw; saves run one after the other.
class FaceStore {
  FaceStore(this.path);
  final String path;
  People people = People();
  Future<void> _pending = Future.value();

  /// A missing or bad file, or one from another model, gives empty People (another model keeps sens and on).
  Future<void> load(String modelId) async {
    try { people = await _readOff(path, modelId); } catch (_) { people = People(); }
  }

  /// Writes the data as it is when this write starts: encoded in an isolate, to a temp file, then renamed over the file.
  Future<void> save(String modelId) => _pending = _pending.then((_) async { try { await _writeOff(path, people.toJson(modelId)); } catch (_) {} });

  /// Empties People and deletes the file, after any save already queued.
  Future<void> clear() {
    people = People();
    return _pending = _pending.then((_) async { try { final f = File(path); if (await f.exists()) await f.delete(); } catch (_) {} });
  }
}
