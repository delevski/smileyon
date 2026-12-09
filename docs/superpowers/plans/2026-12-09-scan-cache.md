# Scan Cache, Login on Upload, Smile and Eyes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The app remembers every analysed photo and every agent ranking on the device, reopens on the last picks, asks for Google only at upload time, and gives smile and open eyes real weight in the selection.

**Architecture:** Two new pure-Dart files hold everything testable: `score.dart` (formulas and ordering rules) and `cache.dart` (the JSON cache, the scan planner, the missing-rank finder). `analyzer.dart` measures prominent faces and moves pixel work to `Isolate.run`. `AppState` in `main.dart` wires them into `scan / discover / rank / init / _onLink`. The server is not touched.

**Tech Stack:** Flutter 3.38.10 (`~/development/flutter/bin/flutter`), Dart 3.10, existing packages only (`path_provider`, `shared_preferences`, `image`, `photo_manager`, `google_mlkit_face_detection`).

**Spec:** `docs/superpowers/specs/2026-12-09-scan-cache-design.md` (Hebrew, owner-approved). Read it before any task; it is the authority.

## Global Constraints

- Branch `scan-cache` in the worktree `/Users/corphd/Desktop/Or codes projects/smileyon-redesign`. Local commits only. Never push, never run `gcloud`, never touch `server/`, `landing/`, the admin panel.
- No new package in `app/pubspec.yaml`.
- No change to the Gemini limits or to how often the agent may be called except to call it less.
- Nothing from the cache and no face image is ever sent to the server. The only network calls remain the existing ones in `api.dart`.
- UI text is Hebrew only, RTL. An English string in the UI is a bug. Hebrew strings in this plan are exact copy.
- Use the existing design system in `app/lib/ui.dart` (`BrandButton`, `Pill`, `EmptyArt`, `Panel`, `tx`, `dx`, colours, `reduceMotion`). No new colours or fonts.
- Existing files are dense (long lines, several statements per line). Match the style of the file you edit. The two new `lib/` files may be more readable.
- Demo data in tests is fictional and labelled as demo.
- Commit message trailer: `Co-Authored-By: Claude Fable 5.2 <noreply@anthropic.com>`.
- Local run loop (the repo has no android/ios scaffolding):
  `SCRATCH=~/development/smileyon_redesign_app bash app/tool/sync.sh && cd ~/development/smileyon_redesign_app && ~/development/flutter/bin/flutter test <file>`
  `flutter analyze` must show no new errors or warnings (44 older infos/warnings exist).
- Nothing here is a device test. Reports must say so.

## Review Focus

1. Corrupt, truncated or unknown-version cache file, or a leftover `.tmp` from an interrupted save: the app starts with an empty cache and does not throw. (Task 2)
2. A photo deleted or edited between sessions: deleted photos disappear from restore and from the cache, an edited photo (`m` changed) is analysed again, a year whose picks were all deleted is omitted. (Task 2)
3. An agent row that omits `smile` or `eyes`: treated as unknown, never as 0, never as a blink. (Tasks 1 and 3)
4. A year where every face photo is a blink: the year still gets candidates and picks. (Task 1)
5. A huge import (700 new photos in one year): one scan analyses at most 500 new plus `perYear` old ones, the rest stay for the next scan. (Task 2)

---

### Task 1: Scoring rules (`score.dart`)

**Files:**
- Create: `app/lib/score.dart`
- Test: `app/test/score_test.dart`

**Interfaces (produces):**

```dart
typedef FaceM = ({double area, double? smile, double? eyes}); // eyes = min(left, right) of that face
({double? smile, double? eyes}) prominent(List<FaceM> faces);
double techScore({required int sharp, required int expo, required int faces, double? smile, double? eyes, required bool big});
bool isBlink(int faces, double? eyes);
double finalScore({required int agentScore, int? agentSmile, int? agentEyes, double? devSmile, double? devEyes, required bool hasFaces, int? match});
List<T> orderCandidates<T>(List<T> byTech, bool Function(T) blink, int take);
List<T> dropAgentBlinks<T>(List<T> byScore, bool Function(T) agentBlink, int keep);
```

Rules (spec section 4):
- `prominent`: faces with `area >= 0.4 * largest area`. `eyes` = minimum of their non-null `eyes`; `smile` = mean of their non-null `smile`; null when none is known or the list is empty.
- `techScore`: `sharp*0.35 + expo*0.2 + faceBonus + (big ? 5 : 0)`, clamped 0..100. `faceBonus` is 0 when `faces == 0`, otherwise `min(15, 6 + 3*faces) + (smile ?? 0.5)*15 + (eyes ?? 0.5)*15`.
- `isBlink`: `faces > 0 && eyes != null && eyes < 0.35`.
- `finalScore`: smile value = `agentSmile` or else `devSmile*100`; same for eyes. Without faces: `agentScore`. With faces: `0.6*agentScore + 0.2*smile + 0.2*eyes`, a component unknown from both sources is replaced by `agentScore`. With `match != null`: `0.5*base + 0.5*match`.
- `orderCandidates`: keeps order, non-blink items first, then blink items, first `take`.
- `dropAgentBlinks`: removes items where `agentBlink` is true, last-ranked first, while more than `keep` items remain; order kept.

- [ ] **Step 1: Write the failing tests** in `app/test/score_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:smileyon_app/score.dart';

void main() {
  test('prominent ignores small background faces', () {
    final r = prominent([(area: 100.0, smile: 0.9, eyes: 0.8), (area: 50.0, smile: 0.5, eyes: 0.2), (area: 30.0, smile: 0.0, eyes: 0.0)]);
    expect(r.smile, closeTo(0.7, 1e-9)); expect(r.eyes, closeTo(0.2, 1e-9));
  });
  test('prominent keeps unknown as null', () {
    expect(prominent([]).eyes, isNull);
    final r = prominent([(area: 10.0, smile: null, eyes: null)]); expect(r.smile, isNull); expect(r.eyes, isNull);
    expect(prominent([(area: 10.0, smile: null, eyes: 0.6), (area: 9.0, smile: 0.4, eyes: null)]).smile, closeTo(0.4, 1e-9));
  });
  test('techScore', () {
    expect(techScore(sharp: 80, expo: 70, faces: 2, smile: 0.8, eyes: 0.9, big: true), closeTo(84.5, 1e-9));
    expect(techScore(sharp: 80, expo: 70, faces: 0, big: false), closeTo(42, 1e-9));
    expect(techScore(sharp: 80, expo: 70, faces: 1, big: false), closeTo(66, 1e-9));
    expect(techScore(sharp: 100, expo: 100, faces: 5, smile: 1, eyes: 1, big: true), 100);
  });
  test('isBlink', () {
    expect(isBlink(1, 0.34), isTrue); expect(isBlink(1, 0.35), isFalse); expect(isBlink(0, 0.1), isFalse); expect(isBlink(2, null), isFalse);
  });
  test('finalScore', () {
    expect(finalScore(agentScore: 90, agentSmile: 0, agentEyes: 0, hasFaces: false), 90);
    expect(finalScore(agentScore: 90, agentSmile: 80, agentEyes: 100, hasFaces: true), closeTo(90, 1e-9));
    expect(finalScore(agentScore: 80, agentSmile: 50, agentEyes: 20, hasFaces: true), closeTo(62, 1e-9));
    expect(finalScore(agentScore: 80, agentSmile: 50, devEyes: 0.9, hasFaces: true), closeTo(76, 1e-9));
    expect(finalScore(agentScore: 80, agentSmile: 50, hasFaces: true), closeTo(74, 1e-9));
    expect(finalScore(agentScore: 90, agentSmile: 80, agentEyes: 100, hasFaces: true, match: 60), closeTo(75, 1e-9));
  });
  test('orderCandidates puts blinks last but never empties a year', () {
    expect(orderCandidates<int>([1, 2, 3, 4, 5], (x) => x.isEven, 4), [1, 3, 5, 2]);
    expect(orderCandidates<int>([2, 4, 6], (x) => true, 2), [2, 4]);
  });
  test('dropAgentBlinks keeps at least keep items', () {
    expect(dropAgentBlinks<int>([9, 8, 7, 6, 5], (x) => x == 8 || x == 6, 3), [9, 7, 5]);
    expect(dropAgentBlinks<int>([9, 8, 7, 6], (x) => x == 8 || x == 6, 3), [9, 8, 7]);
    expect(dropAgentBlinks<int>([9, 8], (x) => true, 3), [9, 8]);
  });
}
```

- [ ] **Step 2: Sync and run** `flutter test test/score_test.dart`. Expected: fails to compile (`score.dart` missing).
- [ ] **Step 3: Implement `app/lib/score.dart`** with the signatures and rules above. No imports except `dart:math`.
- [ ] **Step 4: Run again.** Expected: all pass.
- [ ] **Step 5: Commit** `app/lib/score.dart app/test/score_test.dart`, message `feat(app): scoring rules with real smile and eyes weight`.

---

### Task 2: The cache and the scan planner (`cache.dart`)

**Files:**
- Create: `app/lib/cache.dart`
- Test: `app/test/cache_test.dart`

**Interfaces (produces):**

```dart
const int kAnalysisVersion = 2;
String shortKey(String s); // stable across runs: FNV-1a 32-bit, 8 hex chars. Not String.hashCode.

class ShotRec { final int m, sharp, expo, faces, hash; final double? smile, eyes; final double faceArea; final List<double>? fb; // fb = [l,t,r,b] normalised 0..1
  const ShotRec({required this.m, required this.sharp, required this.expo, required this.faces, required this.hash, this.smile, this.eyes, this.faceArea = 0, this.fb}); }
class RankRec { final String p; final int score, faces; final int? smile, eyes; final String scene, caption, reason; final Map<String, int> match;
  RankRec({required this.p, required this.score, required this.faces, this.smile, this.eyes, this.scene = '', this.caption = '', this.reason = '', Map<String, int>? match}); }
class LastPick { final String id; String? obj; LastPick(this.id, [this.obj]); }
class LastRun { final List<int> years; final String? person; final Map<int, List<LastPick>> picks;
  LastRun(this.years, this.person, this.picks);
  LastRun? filter(Set<String> liveIds); } // drops picks whose id is gone, drops years left empty, null when nothing is left

class ScanCache {
  ScanCache(this.path); final String path;
  int since = 0;          // seconds: when the last scan finished ("t" in the file)
  LastRun? last;
  Future<void> load();    // never throws; bad file or unknown "v" gives an empty cache
  Future<void> save();    // writes "$path.tmp" then renames; never throws
  Future<void> clear();   // empties memory and deletes the file
  ShotRec? shot(String id, int modified);   // null when missing or when the stored m differs
  void putShot(String id, ShotRec r);
  RankRec? rank(String id, String promptKey);  // null when missing or stored under another prompt key
  void putRank(String id, RankRec r);          // merges the match map with an existing record of the same prompt key
  void prune(Set<String> liveIds);             // drops shots and ranks of ids not in the gallery, and filters last
  int get shotCount;
}

typedef PhotoRef = ({String id, int created}); // created = seconds the photo entered the gallery
List<String> planScan({required List<PhotoRef> year, required Set<String> analyzed, required int since, required int perYear, int newCap = 500});
int countNew({required List<PhotoRef> photos, required Set<String> analyzed, required int since});
List<int> missingRanks(List<String> ids, ScanCache c, String promptKey, String? person);
```

File format: exactly the JSON in spec section 1, plus a top-level `"t"` for `since`. Records written under an older `"an"` than `kAnalysisVersion` are dropped from `shots` at load; `ranks` and `last` survive an `an` change.

`planScan` (one year): unanalysed photos with `created > since` are "new", but only when `since > 0`; take up to `newCap` of them, newest first. Then from the remaining unanalysed photos (in the given order) take a uniform sample of up to `perYear`: all of them when there are no more than `perYear`, otherwise index `floor(i * n / perYear)` for `i` in `0..perYear-1`. Result = new ids followed by sample ids.

`countNew`: number of photos with `created > since` not in `analyzed`; 0 when `since == 0`.

`missingRanks`: indices of ids with no rank under `promptKey`, or, when `person != null`, with no `match[person]`.

- [ ] **Step 1: Write the failing tests** in `app/test/cache_test.dart`. Use `Directory.systemTemp.createTempSync()` for the path and delete it in `tearDown`. One test per line below, with these exact assertions:

  - round trip: `putShot('a', ShotRec(m: 5, sharp: 70, expo: 60, faces: 2, hash: 123, smile: null, eyes: 0.8, faceArea: 0.1, fb: [0.1, 0.2, 0.5, 0.6]))`, `putRank('a', RankRec(p: 'k', score: 90, faces: 2, smile: null, eyes: 70, caption: 'כיתוב הדגמה', match: {'p1': 80}))`, `since = 1000`, `last = LastRun([2024], 'p1', {2024: [LastPick('a', 'u/x/1.jpg')]})`; `save()`; a new `ScanCache` on the same path after `load()` returns equal values, with `smile` still null for both.
  - `shot('a', 6)` is null when stored `m` is 5; `shot('a', 5)` is not.
  - `rank('a', 'other')` is null; `rank('a', 'k')!.score == 90`.
  - `putRank` twice with the same prompt key and `match: {'p1': 80}` then `{'p2': 30}` leaves both keys.
  - a file written with `"an": 1` loads with `shotCount == 0` while its `ranks` and `last` are still there.
  - `prune({'b'})` removes shot `a`, rank `a`, and makes `last` null.
  - `LastRun([2024, 2023], null, {2024: [LastPick('a'), LastPick('b')], 2023: [LastPick('c')]}).filter({'a'})` keeps only year 2024 with one pick; `.filter({})` is null.
  - the file content `'{"v":1,"shots":'` (truncated), the content `'[]'`, the content `'{"v":99}'`, and a missing file all load as an empty cache without throwing.
  - a leftover `"$path.tmp"` with garbage does not affect `load()` and a later `save()` succeeds.
  - `save()` into a path whose directory does not exist completes without throwing.
  - `clear()` deletes the file and `shotCount == 0`.
  - `shortKey('abc') == shortKey('abc')`, differs from `shortKey('abd')`, and equals the literal `'1a47e90b'` (FNV-1a 32 of "abc").
  - `planScan`: 1000 refs `id 'p$i'`, `created i` for i in 1..1000 listed newest first, nothing analysed, `since: 0`, `perYear: 120` gives 120 ids, the first is `'p1000'`, no duplicates.
  - `planScan` same list, `since: 990`: length 130, the first ten are `p1000 .. p991` in that order, none of the other 120 is among them.
  - `planScan` with every id analysed: empty.
  - `planScan` with 700 new (`since: 300` on the same list), `perYear: 120`: length 620, the first 500 are `p1000 .. p501`.
  - `planScan` with 50 unanalysed and `perYear: 120`: all 50.
  - `countNew` on the same list with `since: 990` and `analyzed: {'p1000'}` is 9; with `since: 0` is 0.
  - `missingRanks(['a','b','c'], cache, 'k', null)` is `[1, 2]` when only `a` is ranked; with `person: 'p2'` and `a` holding only `p1` it is `[0, 1, 2]`.

- [ ] **Step 2: Sync and run** `flutter test test/cache_test.dart`. Expected: fails to compile.
- [ ] **Step 3: Implement `app/lib/cache.dart`.** Imports: `dart:convert`, `dart:io` only.
- [ ] **Step 4: Run again.** Expected: all pass.
- [ ] **Step 5: Commit** both files, message `feat(app): on-device scan cache and delta scan planner`.

---

### Task 3: Analyzer measures prominent faces off the UI isolate

**Files:**
- Modify: `app/lib/analyzer.dart`, `app/lib/api.dart` (`RankRow`, `Api.rank` parsing), `app/lib/main.dart` (only what no longer compiles, and the reason screen around lines 655-670), `app/test/demo.dart`
- Test: `app/test/analyzer_test.dart`, `app/test/redesign_test.dart`

**Interfaces:**
- Consumes: `prominent`, `techScore`, `FaceM` (Task 1); `ShotRec` (Task 2).
- Produces:

```dart
// analyzer.dart, top level, pure (run through Isolate.run by Analyzer.analyze)
({int sharp, int expo, int hash, int w, int h})? pixelStats(Uint8List jpeg);  // null when the bytes do not decode
Uint8List? cropFaceBytes(Uint8List jpeg, List<double> fb);  // same padding (35% of the larger side) and 192px width as today

// Shot: smile and eyes become double? (null = not measured); new field List<double>? fb
// Shot: ShotRec toRec();  void apply(ShotRec r);  // apply fills the fields and tech from a cache record
// Analyzer: static Future<Uint8List?> cropFace(AssetEntity a, List<double> fb);  // 640px thumbnail, then cropFaceBytes in Isolate.run

// api.dart
// RankRow.smile and RankRow.eyes become int?
// static RankRow RankRow.fromJson(Map o)  // a missing or non-numeric smile/eyes is null; other numeric fields default to 0 as today
```

Behaviour:
- `pixelStats` holds today's sharpness, exposure and dHash maths unchanged (same numbers for the same image).
- `Analyzer.analyze(Shot s)`: gallery thumbnail (640) on the main isolate, `pixelStats` through `Isolate.run`, ML Kit on the main isolate as today. Per face build a `FaceM` (area = box area; smile = `smilingProbability`; eyes = min of the two eye probabilities when both are known, the known one when one is known, else null), then `prominent`. `s.fb` = the largest face box normalised by the thumbnail size. `s.tech = techScore(...)` with `big` = more than 3,000,000 source pixels. It no longer builds `faceCrop`; that field is filled later through `cropFace` only for faces shown on the face screen.
- Reason screen: a device value that is null shows the bar label with the text `לא נמדד` instead of an empty 0 bar. The agent line prints `לא נמדד` for a null agent value. Add one bar `ציון סופי` showing `Pick.score`.

- [ ] **Step 1: Write the failing tests.**
  `app/test/analyzer_test.dart`:
  - `pixelStats` of a flat grey 320x240 JPEG (built with `package:image`): `sharp == 0`, `w == 320`, `h == 240`.
  - `pixelStats` of a 320x240 checkerboard of 8px black and white squares: `sharp > 60`.
  - `pixelStats` twice on the same bytes gives the same `hash`; `pixelStats(Uint8List.fromList([1, 2, 3]))` is null.
  - `cropFaceBytes` of a 400x400 JPEG with `fb [0.25, 0.25, 0.75, 0.75]` decodes to width 192; with `fb [0.5, 0.5, 0.5, 0.5]` returns null.
  - `RankRow.fromJson({'i': 1, 'score': 80})` has `smile == null` and `eyes == null`; `fromJson({'i': 1, 'score': 80, 'smile': 0, 'eyes': 55})` has `smile == 0`, `eyes == 55`.
  - `Shot.toRec()` then `apply()` on a fresh Shot (use `demoShot`) restores sharp, expo, faces, hash, smile, eyes, faceArea, fb and the same `tech`.
  In `app/test/redesign_test.dart` add: on the reason screen, a pick whose shot has `smile = null` shows `לא נמדד` and shows the label `ציון סופי`.
- [ ] **Step 2: Sync and run** both test files. Expected: compile failure.
- [ ] **Step 3: Implement** in `analyzer.dart`, `api.dart`, `main.dart`; update `demo.dart` so it compiles (demo shots keep their values).
- [ ] **Step 4: Run the whole suite** `flutter test` (not `shots_test.dart` goldens) and `flutter analyze`. Expected: all pass, no new analyzer findings.
- [ ] **Step 5: Commit**, message `feat(app): prominent-face smile and eyes, pixel work off the UI isolate`.

---

### Task 4: Scan, discover and rank use the cache

**Files:**
- Modify: `app/lib/main.dart` (`AppState` only: `init`, `scan`, `discover`, `scanAll`, `rank`, `pickTarget`, `uploadPicks`), `app/test/demo.dart`
- Test: `app/test/flow_test.dart`

**Interfaces:**
- Consumes: everything from Tasks 1-3.
- Produces on `AppState`:

```dart
ScanCache? cache;       // null in widget tests (DemoState does not load one); every use tolerates null
String? targetId;       // asset id of the photo the marked face came from (the person key)
Future<void> pickTarget(Uint8List? t, {String? id});
```

Behaviour (spec sections 2, 3, 4):
- `init`: build `ScanCache('${(await getApplicationDocumentsDirectory()).path}/scan_cache.json')`, `load()`. After the gallery list is ready: `prune` with the live ids, and `apply` the record onto every Shot that has a valid one (`cache.shot(id, a.modifiedDateSecond ?? 0)`), collecting them as already analysed.
- `scanAll`: per chosen year `planScan` (refs from `all`, `created` = `a.createDateSecond ?? 0`, `since` = `cache.since`, `perYear`) gives the ids to analyse. Progress text counts only those: `מנתח תמונה X מתוך Y`. After each analysed photo `putShot`; `save()` every 50 photos and at the end; set `cache.since` to now when the analysis loop ends. `analyzed` for the following steps = every Shot of the chosen years that has a record, old or new. With nothing to analyse go straight to ranking.
- `discover`: face options come from analysed Shots of the chosen years with `faces > 0 && fb != null`, sorted by `faceArea * sharp` descending, first 24. Only when fewer than 24 exist, analyse the 14-per-year sample as today (storing records) and recompute. Then fill `faceCrop` for those 24 with `Analyzer.cropFace`; options whose crop is null are dropped.
- `pickTarget(t, id: ...)`: stores `target` and `targetId`; the faces screen passes the Shot's `a.id`.
- `rank`, per year: candidates = analysed, not duplicate, sorted by `tech`; the existing "only photos with faces when a person is set and at least 3 exist" rule stays; then `orderCandidates(cands, (s) => isBlink(s.faces, s.eyes), 23)`. `missingRanks(ids, cache, shortKey(kPromptHe), targetId)` gives the photos to send; only those go through `_rankBatched` (with the existing retry loop). Returned rows are stored with `putRank` (`match: {targetId: r.match}` when a person is set). When the call fails, continue with whatever ranks the cache has for that year and keep today's message; with none, skip the year as today. Picks are built from cache records: skip `match < 40` when a person is set; score = `finalScore(agentScore, agentSmile, agentEyes, devSmile: s.smile, devEyes: s.eyes, hasFaces: s.faces > 0 || rec.faces > 0, match: person set ? match : null)`; sort descending; `dropAgentBlinks(picks, (p) => hasFaces && p.r.eyes != null && p.r.eyes! < 30, picksPerYear)`; take `picksPerYear`. No agent call at all when nothing is missing.
- After ranking: `cache.last = LastRun(sorted years, targetId, picks by year with their obj)`, `save()`.
- `uploadPicks`: after the loop, write each pick's `obj` into `cache.last` and `save()`.

To keep this testable without plugins, put the two decision steps in top-level functions in `main.dart` and call them from `rank`:

```dart
List<Shot> rankCandidates(List<Shot> analyzedOfYear, {required bool person});   // the ordering above, at most 23
List<Pick> buildPicks(List<Shot> cands, List<Uint8List> thumbs, ScanCache c, String promptKey, {String? person, required int keep});
```

- [ ] **Step 1: Write the failing tests** in `app/test/flow_test.dart` (Shots from `demoShot`, a `ScanCache` on a temp path):
  - `rankCandidates` on 30 demo shots where the 5 highest-`tech` ones have `eyes = 0.1`: returns 23, none of those 5 among them.
  - `rankCandidates` on 4 shots that all have `eyes = 0.1`: returns all 4.
  - `rankCandidates(person: true)` with 5 face shots and 5 without: only the 5 face shots.
  - `buildPicks`: three candidates ranked in the cache with scores 90/80/70, all `smile 80`, `eyes 90`, faces 1, `keep: 2`: two picks, first has `score` 88 (0.6*90+16+18).
  - `buildPicks` with a candidate that has no cache record: it is skipped, no throw.
  - `buildPicks(person: 'p1')` drops a candidate whose `match['p1']` is 30 and scores another with base 88 and match 60 at 74.
  - `buildPicks` with four ranked candidates, the second has agent `eyes 10`, `keep: 3`: that one is absent; with `keep: 4` it is present.
  - a candidate whose agent `eyes` is null is never dropped as a blink.
- [ ] **Step 2: Sync and run.** Expected: compile failure.
- [ ] **Step 3: Implement.** Update `DemoState.pickTarget` in `demo.dart` to the new signature.
- [ ] **Step 4: Run the whole suite and `flutter analyze`.** Expected: all pass.
- [ ] **Step 5: Commit**, message `feat(app): scans analyse only new photos, rankings come from the cache`.

---

### Task 5: Reopen on the last picks, new-photos row, full rescan

**Files:**
- Modify: `app/lib/main.dart` (`AppState.init`/`loadYears`, results screen `_results`, years screen `_years`), `app/test/demo.dart`
- Test: `app/test/redesign_test.dart`

**Interfaces:**
- Consumes: `ScanCache.last`, `LastRun.filter`, `countNew`, `Analyzer.cropFace`, `Analyzer.thumb`.
- Produces on `AppState`:

```dart
int newCount = 0;                 // photos added to the chosen years since the last scan
Future<bool> restore();           // true when the last picks were restored and stage is results
Future<void> resetCache();        // clears the cache, results and newCount, goes to the years stage
```

Behaviour (spec section 6):
- Order at start, after the gallery and the cache are loaded: `restore()` succeeds, show results and do not auto-run; otherwise today's `autoDone` logic unchanged.
- `restore`: `cache.last?.filter(liveIds)`; null gives false. Sets `chosenYears` to its years; per pick finds the Shot, reads the `RankRec` (skip the pick when it is missing), builds the 448px thumbnail with `_rankThumb`, recomputes the score with `finalScore`, sets `obj`, and for picks with an `obj` adds it to `cart` and `imgs` as `uploadPicks` does. With a `person`: find that Shot, `cropFace` from its `fb`; on success set `target` and `targetId`, on failure leave both null. Sets `newCount` through `countNew` over the chosen years.
- Results screen: when `newCount > 0`, a row at the top of the feed with the text `נוספו ${st.newCount} תמונות חדשות` and a button `עדכנו` that calls `st.scan()`. Hidden while `st.busy`.
- Years screen: a secondary text action `סריקה מלאה מחדש`. Tapping opens a dialog titled `לסרוק הכול מחדש?` with body `כל תוצאות הסריקה שנשמרו במכשיר יימחקו, והסריקה הבאה תתחיל מההתחלה.`, buttons `ביטול` and `מחקו וסרקו מחדש`; the second calls `st.resetCache()`.
- `newCount` is recomputed after every scan (0 right after one).

- [ ] **Step 1: Write the failing widget tests** in `redesign_test.dart` (`DemoState` gets `restore` and `resetCache` overrides that record into `calls`):
  - results with `newCount = 7` shows `נוספו 7 תמונות חדשות`; tapping `עדכנו` records `scan`.
  - results with `newCount = 0` does not show `תמונות חדשות`.
  - years: tapping `סריקה מלאה מחדש` shows the dialog; `ביטול` records nothing; `מחקו וסרקו מחדש` records `resetCache`.
  - the new row and the dialog produce no overflow at 320x568 with text scale 1.3 (add them to the existing overflow loop's states).
- [ ] **Step 2: Sync and run.** Expected: fail.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the whole suite and `flutter analyze`.**
- [ ] **Step 5: Commit**, message `feat(app): reopen on the last picks, show new photos, full rescan action`.

---

### Task 6: Google sign-in only when it is needed

**Files:**
- Modify: `app/lib/main.dart` (`AppState.init`, `_onLink`, `logout`, `autoRun` message; `_login`, `_results` upload button, `_album`, `_book`, `_cart`, `darkFor` only if a test requires it), `app/test/demo.dart`
- Test: `app/test/redesign_test.dart`

**Interfaces (produces on `AppState`):**

```dart
bool welcomed = false;                 // SharedPreferences 'welcomed'
Future<void> start();                  // first screen primary action: sets welcomed, then the same as skipLogin
Future<void> loginForUpload();         // sets SharedPreferences 'upPending' = true, then login()
```

Behaviour (spec section 5):
- `init`: `Stage.login` only when `token == null && !welcomed`. Otherwise go to the years stage and load the gallery (then Task 5's restore). A stored token counts as welcomed.
- First screen (`_login`): primary button `בואו נתחיל` calls `st.start`; secondary ghost button `כבר יש לי חשבון, התחברות עם Google` calls `st.login`. The old `המשך בלי התחברות (ללא העלאה)` button is removed.
- Upload button on results with `token == null`: opens a bottom sheet with the text `כדי לשמור את הנבחרות בענן הפרטי שלכם צריך להתחבר עם Google` and a `BrandButton('התחברות עם Google')` that closes the sheet and calls `st.loginForUpload()`. With a token it calls `uploadPicks` as today.
- Album, book and cart tabs with `token == null`: the existing empty art with the existing explanatory text plus a `BrandButton('התחברות עם Google')` calling `st.login`.
- `_onLink`: stores the token and sets `welcomed`. Stage and tab stay as they are, except `Stage.login` becomes `Stage.years`. `loadYears` runs only when `all` is empty. When `upPending` is set: clear it, and if there are results call `uploadPicks`.
- `init` with a token, `upPending` set and restored results: clear the flag and call `uploadPicks` (the process may have been killed while the browser was open).
- `logout`: removes the token, clears `album`, `imgs`, `cart`, `upMsg`, `upOk`; keeps the stage, the results and the cache.
- `autoRun` finishing without a token keeps its message; the results screen already offers the sheet through the upload button.

- [ ] **Step 1: Write the failing widget tests** (update `login keeps both actions`, `logout is wired` and any test that relied on the removed button):
  - the first screen shows `בואו נתחיל` and `כבר יש לי חשבון, התחברות עם Google`; taps record `start` and `login`; `המשך בלי התחברות` is absent.
  - results with `token = null`: tapping `העלו את הנבחרות` shows the sheet text, records no `uploadPicks`; tapping `התחברות עם Google` in the sheet records `loginForUpload` and closes the sheet.
  - results with a token: tapping the upload button records `uploadPicks` and shows no sheet.
  - tabs 1, 2 and 3 with `token = null` show a `התחברות עם Google` button that records `login`.
  - the sheet and the three signed-out tabs produce no overflow at 320x568 with text scale 1.3.
- [ ] **Step 2: Sync and run.** Expected: fail.
- [ ] **Step 3: Implement.** `DemoState` overrides `start` and `loginForUpload`.
- [ ] **Step 4: Run the whole suite and `flutter analyze`.**
- [ ] **Step 5: Commit**, message `feat(app): Google sign-in is asked for at upload time`.

---

### Task 7: Version, docs, screenshots, full check

**Files:**
- Modify: `app/pubspec.yaml` (`version: 0.10.0+13`), `app/lib/main.dart` (header label `v0.10.0 (13)`), `app/test/redesign_test.dart` (version test, English-strings test if it lists files), `app/test/shots_test.dart` (add: first screen, sign-in sheet, results with the new-photos row, reason screen with `לא נמדד`), `CLAUDE.md`

- [ ] **Step 1:** Bump the version in both places and update the version test. Run it; expected pass.
- [ ] **Step 2:** In `CLAUDE.md` update: "Repo state" (branch `scan-cache` at 0.10.0+13 on top of `redesign`), the app half of "Selection pipeline" (delta scans, on-device cache file, prominent-face smile and eyes, blink ordering, final score formula, cached agent rankings), the "Flutter app" paragraph (first screen without Google, sign-in at upload, reopen on last picks). State that none of it has run on a device.
- [ ] **Step 3:** Regenerate screenshots: `flutter test test/shots_test.dart --update-goldens`. Look at each new PNG with the Read tool and fix anything clipped, overlapping or in English.
- [ ] **Step 4:** Full run: `flutter analyze` and `flutter test`. Expected: every test passes; analyzer shows no new findings.
- [ ] **Step 5: Commit**, message `chore(app): 0.10.0+13, docs and screenshots for the scan cache`.
