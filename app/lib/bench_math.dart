// Comparison maths of the dev-only scan-speed benchmark. Pure Dart: no Flutter, no plugins, no logging or storing of asset ids.
import 'dart:math' as math;

typedef BFace = ({List<double> b, double wPx, bool el, double? smile, double? eyes}); // b = normalised [l,t,r,b]
typedef BPhoto = ({int ms, int w, int h, bool quick, String? err, List<BFace> faces, int sharp, int expo, int hash, int tSec}); // tSec = capture time, seconds

double iou(List<double> a, List<double> b) {
  final w = math.min(a[2], b[2]) - math.max(a[0], b[0]), h = math.min(a[3], b[3]) - math.max(a[1], b[1]); if (w <= 0 || h <= 0) return 0;
  final i = w * h, u = (a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - i; return u <= 0 ? 0 : i / u;
}

/// 8 runs of 25 consecutive photos. null when fewer than runs*len photos.
List<String>? pickSample(List<({String id, DateTime date})> all, {int runs = 8, int len = 25}) {
  if (all.length < runs * len) return null;
  final s = [...all]..sort((a, b) { final c = a.date.compareTo(b.date); return c != 0 ? c : a.id.compareTo(b.id); });
  final ys = <int, List<String>>{}; for (final p in s) { (ys[p.date.year] ??= []).add(p.id); }
  final ks = ys.keys.where((y) => ys[y]!.length >= len).toList()..sort(); final yc = ks.length; if (yc == 0) return null;
  final cnt = List.filled(yc, 0);
  if (yc >= runs) { for (var k = 0; k < runs; k++) { cnt[k * yc ~/ runs]++; } }
  else { // every usable year gets one run, the rest go one at a time to the year with the largest photos / (runs there + 1), ties to the earlier year
    for (var i = 0; i < yc; i++) { cnt[i] = 1; }
    for (var k = yc; k < runs; k++) { var best = 0; for (var i = 1; i < yc; i++) { if (ys[ks[i]]!.length * (cnt[best] + 1) > ys[ks[best]]!.length * (cnt[i] + 1)) best = i; } cnt[best]++; }
  }
  final out = <String>[];
  for (var yi = 0; yi < yc; yi++) {
    final r = cnt[yi]; if (r == 0) continue; final ids = ys[ks[yi]]!, n = ids.length; var end = 0;
    for (var j = 0; j < r; j++) {
      var st = ((j + 0.5) * n / r - len / 2).round().clamp(0, n - len); if (st < end) st = end; if (st + len > n) return null;
      out.addAll(ids.sublist(st, st + len)); end = st + len;
    }
  }
  return out;
}

/// Union faces of one photo over the runs, in the given run order: a face joins the not-yet-taken (in this run) union face with the highest IoU >= 0.4 against that union face's first box (pairs are assigned best IoU first, so the listing order inside a run does not matter), else opens a new one.
/// found[u][r] = index of union face u in run r's face list, or -1. A run whose photo has err != null gives null for that run (not -1).
({List<List<double>> boxes, List<List<int?>> found}) unionFaces(List<BPhoto> perRun) {
  final boxes = <List<double>>[], maps = <Map<int, int>>[]; // maps[r]: union index -> face index
  for (final ph in perRun) {
    final m = <int, int>{}; maps.add(m); if (ph.err != null) continue;
    // best overlaps first, so listing order does not decide: pairs (face, earlier union face) with IoU >= 0.4, highest IoU assigned first
    final nb = boxes.length, cand = <({int i, int q, double v})>[];
    for (var i = 0; i < ph.faces.length; i++) { for (var q = 0; q < nb; q++) { final v = iou(boxes[q], ph.faces[i].b); if (v >= 0.4) cand.add((i: i, q: q, v: v)); } }
    cand.sort((x, y) { final c = y.v.compareTo(x.v); return c != 0 ? c : (x.q != y.q ? x.q.compareTo(y.q) : x.i.compareTo(y.i)); });
    final used = <int>{};
    for (final c in cand) { if (used.contains(c.i) || m.containsKey(c.q)) continue; used.add(c.i); m[c.q] = c.i; }
    for (var i = 0; i < ph.faces.length; i++) { if (!used.contains(i)) { boxes.add(ph.faces[i].b); m[boxes.length - 1] = i; } }
  }
  final found = [for (var u = 0; u < boxes.length; u++) [for (var r = 0; r < perRun.length; r++) perRun[r].err != null ? null : (maps[r][u] ?? -1)]];
  return (boxes: boxes, found: found);
}

/// A union face is disputed when at least one run found it and at least one run with a result did not.
bool disputed(List<int?> foundRow) => foundRow.any((v) => v != null && v >= 0) && foundRow.any((v) => v == -1);

int _pop(int x) { var n = 0; while (x != 0) { x &= x - 1; n++; } return n; }

/// Product duplicate rule (hash distance <= 5, less than 3 hours apart, consecutive in capture order). The chain rule (each photo against the previous one in capture order) is deliberately simpler than the product's `Analyzer.markDuplicates`, which compares against every kept photo. Returns per photo the index of its group's keeper by (sharp, expo) alone; keeper[i] == i for a kept photo.
List<int> dupKeepers(List<BPhoto> ref) {
  final o = List.generate(ref.length, (i) => i)..sort((a, b) { final c = ref[a].tSec.compareTo(ref[b].tSec); return c != 0 ? c : a.compareTo(b); });
  final k = List.generate(ref.length, (i) => i); var gs = 0; // group start in o
  void close(int e) { var best = o[gs]; for (var x = gs + 1; x < e; x++) { final c = ref[o[x]], b = ref[best]; if (c.sharp > b.sharp || (c.sharp == b.sharp && c.expo > b.expo)) best = o[x]; } for (var x = gs; x < e; x++) { k[o[x]] = best; } }
  for (var x = 1; x < o.length; x++) {
    final a = ref[o[x - 1]], b = ref[o[x]];
    if (!(_pop(a.hash ^ b.hash) <= 5 && (b.tSec - a.tSec).abs() < 3 * 3600)) { close(x); gs = x; }
  }
  if (o.isNotEmpty) close(o.length); return k;
}

/// Share of pairs (i<j) whose same-person answer differs between a and b; ids are person ids per matched face, -1 = no person. 0 when fewer than 2 faces.
double pairChange(List<int> a, List<int> b) {
  if (a.length != b.length) throw ArgumentError('pairChange: lengths differ (${a.length} vs ${b.length})');
  final n = a.length; if (n < 2) return 0; var d = 0, t = 0;
  for (var i = 0; i < n; i++) { for (var j = i + 1; j < n; j++) { t++; if ((a[i] >= 0 && a[i] == a[j]) != (b[i] >= 0 && b[i] == b[j])) d++; } }
  return d / t;
}
