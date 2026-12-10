import 'dart:math';

typedef FaceM = ({double area, double? smile, double? eyes}); // eyes = min(left, right) of that face

/// Smile (mean) and eyes (min) over the prominent faces: area >= 40% of the largest. Null when unknown.
({double? smile, double? eyes}) prominent(List<FaceM> faces) {
  if (faces.isEmpty) return (smile: null, eyes: null);
  final big = faces.map((f) => f.area).reduce(max);
  final main = faces.where((f) => f.area >= 0.4 * big).toList();
  final smiles = main.map((f) => f.smile).whereType<double>().toList();
  final eyes = main.map((f) => f.eyes).whereType<double>().toList();
  return (smile: smiles.isEmpty ? null : smiles.reduce((a, b) => a + b) / smiles.length, eyes: eyes.isEmpty ? null : eyes.reduce(min));
}

double techScore({required int sharp, required int expo, required int faces, double? smile, double? eyes, required bool big}) {
  final bonus = faces == 0 ? 0.0 : min(15, 6 + 3 * faces) + (smile ?? 0.5) * 15 + (eyes ?? 0.5) * 15;
  return (sharp * 0.35 + expo * 0.2 + bonus + (big ? 5 : 0)).clamp(0, 100).toDouble();
}

bool isBlink(int faces, double? eyes) => faces > 0 && eyes != null && eyes < 0.35;

double finalScore({required int agentScore, int? agentSmile, int? agentEyes, double? devSmile, double? devEyes, required bool hasFaces, int? match}) {
  double base = agentScore.toDouble();
  if (hasFaces) {
    final smile = agentSmile?.toDouble() ?? (devSmile == null ? null : devSmile * 100);
    final eyes = agentEyes?.toDouble() ?? (devEyes == null ? null : devEyes * 100);
    base = 0.6 * agentScore + 0.2 * (smile ?? agentScore) + 0.2 * (eyes ?? agentScore);
  }
  return match == null ? base : 0.5 * base + 0.5 * match;
}

/// Keeps order, non-blink items first, then blink items; first [take].
List<T> orderCandidates<T>(List<T> byTech, bool Function(T) blink, int take) =>
    [...byTech.where((x) => !blink(x)), ...byTech.where(blink)].take(take).toList();

/// Drops agent-flagged blinks, last-ranked first, while more than [keep] items remain.
List<T> dropAgentBlinks<T>(List<T> byScore, bool Function(T) agentBlink, int keep) {
  final out = [...byScore];
  for (var i = out.length - 1; i >= 0 && out.length > keep; i--) { if (agentBlink(out[i])) out.removeAt(i); }
  return out;
}

/// One item from each list in turn, skipping items already taken (by identity), until [take] items or every list is used up.
List<T> roundRobin<T>(List<List<T>> lists, int take) {
  final out = <T>[], seen = Set<T>.identity(), pos = List.filled(lists.length, 0);
  var more = true;
  while (more && out.length < take) {
    more = false;
    for (var i = 0; i < lists.length && out.length < take; i++) {
      final l = lists[i];
      while (pos[i] < l.length && seen.contains(l[pos[i]])) { pos[i]++; }
      if (pos[i] < l.length) { final x = l[pos[i]++]; seen.add(x); out.add(x); more = true; }
    }
  }
  return out;
}
