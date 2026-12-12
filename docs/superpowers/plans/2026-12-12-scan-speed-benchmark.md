# Scan Speed Benchmark (stages A and B) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A dev-only benchmark inside the app that runs different analysis settings on one fixed set of 200 of the owner's photos, and a Hebrew comparison report from which the owner chooses the settings for the product.

**Architecture:** `Analyzer.analyze` gains a settings object whose default is today's behaviour. Pure comparison maths lives in one file with unit tests; a runner executes a queue of runs and writes results; two dev-only Hebrew screens start runs and collect the owner's face marks; two scripts on the Mac sample battery, heat and memory over adb and build the report tables. Nothing in the release build changes.

**Tech Stack:** Flutter 3.38.10 / Dart, `google_mlkit_face_detection`, `photo_manager` 3.12.0, `path_provider` (already a dependency), adb, Python 3 (standard library only). No new packages.

**Spec:** `docs/superpowers/specs/2026-12-12-scan-speed-background-design.md` (stages A and B, and its "Clarifications after the builder check"). Stages C to F get their own plans after the owner has chosen from the report.

## Global Constraints

- Branch `scan-speed`, cut from `scan-control` after 0.12.0's final whole-branch review. No push, no Cloud Build run, no merge, no release build without the owner's fresh approval.
- The repo is public: no secret, no photo, no face crop, no embedding, no asset id, no file name of a photo and no person identity in any committed file, in the export file or in logcat.
- No product behaviour change: `DetCfg.product` equals today's constants (2048, accurate, `minFace` 0.02, quick pass on, `par` 1). No version bump; the header label stays `v0.12.0 (19)`.
- Benchmark code and screens exist only when `kReleaseMode` is false.
- The benchmark never reads or writes `scan_cache.json`, `faces.json` or `scan_job.json`.
- All UI text is Hebrew RTL, including the dev-only screens. English on screen is a bug.
- Timings come only from a profile build of the `.dev` variant (`app.smileyon.smileyon_app.dev`) with the phone unplugged, adb over Wi-Fi.
- Sample: 200 photos, 8 runs of 25 consecutive photos. Face matching: IoU >= 0.4. Marking cap: 300 disputed faces, recognition-eligible first, then by size. Duplicate rule: hash distance <= 5 within 3 hours.
- No new package. Code style: match the dense style of the file being edited.
- Tests run in a fresh Flutter project, as in the 0.12.0 plan: copy `app/lib`, `app/test`, `app/assets`, `app/pubspec.yaml` into a `flutter create` project, run `app/patch.py`, then `flutter analyze` and `flutter test`. Baseline before this plan: 330 pass, 27 skipped, 0 fail; `flutter analyze` 39 issues, none new allowed.
- A number in the report is either measured in these runs or marked as not measured. Results describe one phone (Samsung SM_S942B, Android 17) and the report says so.

## Review Focus

1. A sample photo was deleted from the gallery between runs: the run stops with a Hebrew message and is not saved; no photo is substituted. (Task 3)
2. The app is killed or the phone locks in the middle of a run: the partial run is not counted as complete, and the queue starts that run again from its first photo. (Task 3)
3. Detection fails or hangs in a run: the photo is stored with its error, left out of face comparisons, and counted in the export; the timeout rule that skips the rest of a scan is reset at the start of every run. (Tasks 2, 3)
4. Fewer than 200 photos, or "selected photos" access: the benchmark screen says so in Hebrew and starts nothing. (Tasks 2, 4)
5. A scan is running or `busy` is set: the benchmark cannot start; and while a benchmark runs, the scan buttons do not start a scan. (Task 4)

---

### Task 0: Branch

- [ ] **Step 1:** Confirm in the ledger of the 0.12.0 plan that its final review is complete. If not, stop: this plan starts after it.
- [ ] **Step 2:** In the worktree `/Users/corphd/Desktop/Or codes projects/smileyon-scan-control`: `git checkout -b scan-speed`. Run the test suite once and record the counts as this plan's baseline.

### Task 1: Settings object in the analyser

**Files:**
- Modify: `app/lib/analyzer.dart` (`Analyzer.analyze`, the two detector fields)
- Test: `app/test/detcfg_test.dart`

**Interfaces — produces:**

```dart
class DetCfg {
  final int px; final bool accurate; final double minFace; final bool quickPass; final int par;
  const DetCfg({this.px = kDetectPx, this.accurate = true, this.minFace = kDetectMinFace, this.quickPass = true, this.par = 1});
  static const product = DetCfg();
  Map<String, dynamic> toJson(); static DetCfg fromJson(Map<String, dynamic> j);
}
/// Called once per analysed photo whose detection ran: the faces kept and the size of the image they were found on.
typedef FacesOut = void Function(List<RawFace> raws, int w, int h, bool quick);
static Future<bool> Analyzer.analyze(Shot s, {DetCfg cfg = DetCfg.product, int slot = 0, FacesOut? onFaces});
```

- The large-image detector is taken from a map keyed by `(cfg.accurate, cfg.minFace, slot)`, created on first use; the key `(true, kDetectMinFace, 0)` must be the existing `_det` instance. The quick-pass detector gets one instance per `slot`; slot 0 is the existing `_detFast` (also used by `faceUnion`).
- `cfg.quickPass == false`: the quick pass is not called and its time is not counted.
- `cfg.px` replaces `kDetectPx` in the `capPx` call. `cfg.par` is not read by `analyze`; callers use it.
- `Analyzer.timing` keeps its meaning (totals since `newScan`).

- [ ] **Step 1: Failing tests** in `detcfg_test.dart`:

```dart
test('product settings are today\'s constants', () {
  const c = DetCfg.product;
  expect([c.px, c.accurate, c.minFace, c.quickPass, c.par], [2048, true, 0.02, true, 1]);
});
test('json round trip', () {
  const c = DetCfg(px: 1280, accurate: false, minFace: 0.04, quickPass: false, par: 3);
  final d = DetCfg.fromJson(c.toJson());
  expect([d.px, d.accurate, d.minFace, d.quickPass, d.par], [1280, false, 0.04, false, 3]);
});
```

- [ ] **Step 2:** Run `flutter test test/detcfg_test.dart`; expect a compile failure (`DetCfg` undefined).
- [ ] **Step 3:** Implement as above.
- [ ] **Step 4:** Full `flutter test`: baseline counts plus the 2 new tests, 0 failures. `flutter analyze`: no new issue.
- [ ] **Step 5:** Commit `feat(app): analysis settings object, default unchanged`.

### Task 2: Comparison maths (pure Dart)

**Files:**
- Create: `app/lib/bench_math.dart`
- Test: `app/test/bench_math_test.dart`

**Interfaces — produces** (no Flutter, no plugins imported):

```dart
typedef BFace = ({List<double> b, double wPx, bool el, double? smile, double? eyes}); // b = normalised [l,t,r,b]
typedef BPhoto = ({int ms, int w, int h, bool quick, String? err, List<BFace> faces, int sharp, int expo, int hash, int tSec}); // tSec = capture time, seconds
double iou(List<double> a, List<double> b);
/// 8 runs of 25 consecutive photos. null when fewer than runs*len photos.
List<String>? pickSample(List<({String id, DateTime date})> all, {int runs = 8, int len = 25});
/// Union faces of one photo over the runs, in the given run order: a face joins the first union face whose first box has IoU >= 0.4 with it, else opens a new one.
/// found[u][r] = index of union face u in run r's face list, or -1. A run whose photo has err != null gives null for that run (not -1).
({List<List<double>> boxes, List<List<int?>> found}) unionFaces(List<BPhoto> perRun);
/// A union face is disputed when at least one run found it and at least one run with a result did not.
bool disputed(List<int?> foundRow);
/// Product duplicate rule (hash distance <= 5, less than 3 hours apart, consecutive in capture order). Returns per photo the index of its group's keeper by (sharp, expo) alone; keeper[i] == i for a kept photo.
List<int> dupKeepers(List<BPhoto> ref);
/// Share of pairs (i<j) whose same-person answer differs between a and b; ids are person ids per matched face, -1 = no person. 0 when fewer than 2 faces.
double pairChange(List<int> a, List<int> b);
```

`pickSample` rule: photos sorted by date ascending, grouped by year, only years with at least `len` photos are used (`Y` years). Run `k` (0..runs-1) goes to year index `k * Y ~/ runs` when `Y >= runs`, otherwise `k % Y`. A year that received `r` runs with `n` photos starts its `j`-th run at `((j + 0.5) * n / r - len / 2).round().clamp(0, n - len)`; if two runs in a year would overlap, the later one starts where the earlier ends, and if it no longer fits the function returns null. The result is the ids in date order.

- [ ] **Step 1: Failing tests**, at least:

```dart
test('iou', () { expect(iou([0,0,.5,.5],[0,0,.5,.5]), 1); expect(iou([0,0,.5,.5],[.5,.5,1,1]), 0); expect(iou([0,0,.4,.4],[.2,0,.6,.4]), closeTo(1/3, 1e-9)); });
test('pickSample: 200 ids, 8 blocks of 25 consecutive, deterministic', () { /* 10 years x 100 photos: length 200, no id twice, each block's 25 ids are consecutive in date order within one year, two calls give the same list */ });
test('pickSample: under 200 photos gives null', () { /* 199 photos */ });
test('pickSample: 3 years share 8 runs without overlap', () { /* 3 years x 300 */ });
test('unionFaces: same face in two runs is one union face, a face only one run found is disputed', () {});
test('unionFaces: a run with an error is null in the row and never makes a face disputed by itself', () {});
test('dupKeepers: of three near-identical photos within 3 hours the sharpest keeps, a photo 4 hours later is its own keeper', () {});
test('pairChange: identical grouping 0; one face moved to another person changes exactly the pairs it is in', () { expect(pairChange([1,1,2],[1,1,2]), 0); expect(pairChange([1,1,2],[1,2,2]), closeTo(2/3, 1e-9)); });
```

- [ ] **Step 2:** Run; expect compile failure.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** `flutter test test/bench_math_test.dart`: all pass.
- [ ] **Step 5:** Commit `feat(app): benchmark comparison maths`.

### Task 3: Runner and files

**Files:**
- Create: `app/lib/bench.dart`
- Test: `app/test/bench_test.dart`

**Interfaces — consumes:** Task 1 (`DetCfg`, `Analyzer.analyze` with `slot` and `onFaces`), Task 2 (all of it), `People` and `sim` from `people.dart`, `Analyzer.list`, `Analyzer.newScan`, `Analyzer.timing`.

**Interfaces — produces:**

```dart
/// The queue, in order. Phase 2 names end in '-B' and take their size from [Bench.bestPx].
const List<({String name, DetCfg cfg, int phase})> kBenchRuns; // see table below
class Bench extends ChangeNotifier {
  Bench({required Directory priv, required Directory? pub, Future<bool> Function(Shot, {DetCfg cfg, int slot, FacesOut? onFaces})? analyze, Future<List<Shot>> Function()? list, int Function()? nowMs, int Function()? rss, int coolMs = 300000});
  static const enabled = !kReleaseMode;
  bool running; String? runName; int done, total; String msg; // msg: Hebrew, '' when nothing to say
  int? bestPx; // set by setBest; phase 2 cannot start while null
  List<String> get finished; // names of runs with a complete result file
  Future<bool> prepare();           // loads or creates the sample; false with msg when it cannot
  Future<void> runQueue(int phase); // runs every unfinished run of the phase, in order, with the cool-down before each
  void stop();                      // ends after the photo in flight; the partial run is discarded
  List<({int photo, int face, List<double> box})> disputes(); // capped and ordered per the spec
  Future<void> mark(int photo, int face, String v); // 'f' | 'n' | 'u'
  Future<void> unmarkLast();
  Future<void> setBest(int px);
  Future<void> writeExport();       // aggregates only; also logged between the lines SMYBENCH-BEGIN and SMYBENCH-END
}
```

Run queue:

| name | px | accurate | minFace | quick | par | phase |
|---|---|---|---|---|---|---|
| `ref-a` | 2048 | yes | 0.02 | on | 1 | 1 |
| `s1536`, `s1280`, `s1024` | 1536, 1280, 1024 | yes | 0.02 | on | 1 | 1 |
| `noquick-2048` | 2048 | yes | 0.02 | off | 1 | 1 |
| `p2-2048`, `p3-2048` | 2048 | yes | 0.02 | on | 2, 3 | 1 |
| `ref-b` | as `ref-a` | | | | | 1 |
| `mf04-B` | best | yes | 0.04 | on | 1 | 2 |
| `fast-B` | best | no | 0.02 | on | 1 | 2 |
| `noquick-B`, `p2-B`, `p3-B` | best | yes | 0.02 | off / on / on | 1 / 2 / 3 | 2 (skipped when best is 2048: phase 1 has them) |
| `ref-c` | as `ref-a` | | | | | 2 |

Behaviour the tests pin:

- Files, all under `priv/bench/` (the app documents directory): `sample.json` (asset ids), `<name>.json` (per photo `BPhoto` and the run's wall time, `Analyzer.timing`, highest `rss` sample, frame figures, start and end clock time in epoch ms), `<name>.private.json` (embeddings and person ids per face), `marks.json`, `best.json`. A run file is written once, at the end, through a temp file and rename: a file that exists is a complete run.
- `pub` is the app's external files directory (`getExternalStorageDirectory()`), or null. `writeExport` writes `pub/bench/export.json`. Before each run, after the cool-down, the runner waits while `pub/bench/hold` exists (checked every 5 s).
- The export holds, per run: settings, counts, timings, per-photo `ms`, `quick`, face count, eligible-face count and error flag, indexed by position in the sample (0..199); the figures of the comparison below; and no id, name, box, crop or vector.
- A run: `Analyzer.newScan()`, then the sample in order with `cfg.par` analyses in flight, each with its own `slot` (0..par-1), on fresh `Shot` objects from the current gallery listing. A sample id missing from the listing: stop, `msg = 'תמונה מהמדגם נמחקה מהגלריה, ההרצה נעצרה'`, nothing saved. Analysis returning false or throwing: the photo is stored with `err`.
- Frame figures: `SchedulerBinding.instance.addTimingsCallback` for the run's duration: frame count, worst total frame time, count over 32 ms.
- After a run: its eligible faces go through `_recs`' result (`Shot.faceRecs`) into a fresh `People` at normal sensitivity, `finish()`, and the person id of each face is stored in the private file.
- Comparison (in `writeExport`, reference = `ref-a`, union faces built over the finished runs in queue order): per run, faces found, lost and added against the reference; with marks: missed (marked `f`, not found), false (found, marked `n`), each also for eligible faces only; disputed faces not marked; changed pairs (`pairChange` over faces matched to the reference and eligible in both); people shown (3 faces or more); mean and 10th-percentile `sim` between the two runs' vectors of matched faces; photos with errors. For the reference: the duplicate simulation from `dupKeepers` (photos skipped, summed `ms` of their accurate detection saved, groups whose keeper differs from the product's choice by `tech`, how many of those have lower eyes or smile on the skip rule's keeper, people that lose faces and people that drop under 3 faces when the skipped photos' faces are removed), also for groups of 3 or more only.
- `disputes()`: union faces that are disputed, eligible in any run first, then by box width descending, at most 300; faces already marked are left out.

- [ ] **Step 1: Failing tests** in `bench_test.dart`, with a fake `analyze` (fills a `Shot` and calls `onFaces` from a table), a fake `list` and temp directories:

```dart
test('a queue phase writes one complete file per run and skips finished runs on the next call', () {});
test('stop in the middle of a run leaves no file for it; the next runQueue starts it from photo 0', () {});
test('a missing sample photo stops the run with the Hebrew message and saves nothing', () {});
test('par 3 keeps at most 3 analyses in flight and uses slots 0, 1, 2', () {});
test('an analysis that throws is stored as an error and is not a lost face', () {});
test('the run never touches scan_cache.json, faces.json or scan_job.json in priv', () {});
test('export has no asset id, no box and no vector', () { /* the export text contains none of the fake ids; its keys are from a fixed allow-list */ });
test('disputes are capped at 300, eligible first, then by width', () {});
test('missed and false counts follow the marks', () {});
test('phase 2 does not start without bestPx; with best 2048 it runs only mf04-B, fast-B and ref-c', () {});
test('the runner waits while the hold file exists', () {});
```

- [ ] **Step 2:** Run; expect compile failure.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** `flutter test test/bench_test.dart` passes; full suite passes; `flutter analyze` adds nothing.
- [ ] **Step 5:** Commit `feat(app): benchmark runner, files and export`.

### Task 4: Dev-only screens

**Files:**
- Create: `app/lib/bench_ui.dart`
- Modify: `app/lib/main.dart` (the version label at the `'v0.12.0 (19)'` `Text`; one guard in `startScan`)
- Modify: `CLAUDE.md` (short subsection "Scan benchmark (dev builds only)": what it is, where its files are, that it is absent from release)
- Test: `app/test/bench_ui_test.dart`

**Interfaces — consumes:** `Bench` (Task 3). **Produces:** `class BenchScreen extends StatelessWidget { const BenchScreen({super.key, required this.bench}); }`, `class MarkScreen extends StatelessWidget { const MarkScreen({super.key, required this.bench}); }`, `AppState.bench` (null when `Bench.enabled` is false).

- Entry: long press on the version label opens `BenchScreen`, only when `Bench.enabled`, `!busy` and no scan job is live. Key: `bench-open`.
- `BenchScreen` (keys in brackets): title `מדידת מהירות הסריקה`; a line with the sample state (`המדגם: 200 תמונות` or the reason there is none: `במדגם צריכות להיות 200 תמונות לפחות`, `נדרשת גישה לכל התמונות`); buttons `הריצו את שלב 1` [`bench-p1`], `הריצו את שלב 2` [`bench-p2`, disabled with `קודם סמנו פנים ובחרו גודל` while `bestPx` is null], `עצרו` [`bench-stop`], `סימון פנים (N)` [`bench-mark`], `ייצוא התוצאות` [`bench-export`]; while running: run name position (`הרצה 3 מתוך 8`), `נותחו N מתוך 200`, and `ממתינים להתקררות` during the cool-down; the list of finished runs with total time and seconds per photo. The best size is chosen from a row of four buttons `2048`, `1536`, `1280`, `1024` [`bench-best-<px>`].
- While a run is in progress the screen is kept on (`AppState.keepAwake`) and system back asks `לעצור את המדידה?` (`עצרו` / `המשיכו`).
- `MarkScreen`: one disputed face at a time, cut from the photo through `Analyzer.cropFace`, the whole photo small beneath it with the box drawn; `פנים` [`mark-f`], `לא פנים` [`mark-n`], `לא בטוח` [`mark-u`], `בטלו את האחרון` [`mark-undo`]; counter `N מתוך M`; when none are left: `אין עוד פנים לסימון`.
- `AppState.startScan` returns without starting while `bench?.running == true`.

- [ ] **Step 1: Failing widget tests** (fake `Bench` state, fictional painted images as in `test/demo.dart`):

```dart
testWidgets('long press on the version label opens the benchmark screen; a scan in progress blocks it', (t) async {});
testWidgets('phase 2 is disabled until a best size is chosen', (t) async {});
testWidgets('marking: the three answers call mark with f, n, u and advance; undo goes back one', (t) async {});
testWidgets('no Latin letters on either screen except run names and numbers', (t) async { /* same regex approach as the 0.12.0 no-Latin test, allowing the run names of kBenchRuns */ });
testWidgets('under 200 photos and limited access show their Hebrew lines and start nothing', (t) async {});
test('Bench.enabled is the negation of kReleaseMode', () { expect(Bench.enabled, !kReleaseMode); });
testWidgets('startScan does nothing while a benchmark runs', (t) async {});
```

- [ ] **Step 2:** Run; expect failures.
- [ ] **Step 3:** Implement. Every reference to `BenchScreen`, `MarkScreen` and `Bench` in `main.dart` is behind `if (Bench.enabled)` so the release build drops them.
- [ ] **Step 4:** Full suite and `flutter analyze` as in the Global Constraints. Build check on the Mac in the fresh project: `flutter build apk --release --target-platform android-arm64`, then `strings` over `lib/arm64-v8a/libapp.so` from the APK finds neither `SMYBENCH-BEGIN` nor `מדידת מהירות הסריקה` (as UTF-8 and UTF-16); the same check on a profile APK finds `SMYBENCH-BEGIN`. This release APK is a local check only and is not installed or published.
- [ ] **Step 5:** Commit `feat(app): dev-only benchmark and face marking screens`.

### Task 5: Mac scripts

**Files:**
- Create: `tools/bench/sample.sh`, `tools/bench/report.py`, `tools/bench/README.md`
- Test: `tools/bench/test_report.py` (`python3 -m unittest`), with a fictional `export.json` and CSV

- `sample.sh <out.csv>`: every 10 s over adb appends `epoch_ms,level,charge_uah,batt_temp_c,thermal_status,pss_kb` from `dumpsys battery` (`level`, `Charge counter` when present, `temperature` / 10), `dumpsys thermalservice` (the current status number) and `dumpsys meminfo app.smileyon.smileyon_app.dev` (TOTAL PSS); an empty field when a value is not reported. It refuses to start when `dumpsys battery` shows the phone as plugged in. After the first reading it keeps `T0`; while the temperature is above `T0 + 1.0` and the export directory is reachable it keeps the file `bench/hold` present in the app's external files directory, and removes it otherwise.
- `report.py <export.json> <samples.csv> <out.md>`: joins each run's start and end time with the CSV and writes the Hebrew report: the table of runs (seconds per photo, total, expected time for 983 photos, faces found, lost, added, missed, false, eligible-only variants, changed pairs, people shown, vector similarity, errors, highest memory, battery used, temperature at start and end and highest thermal status, slow-frame share), the noise line from `ref-a` against `ref-b` / `ref-c`, the duplicate simulation, and for each run whether it passes the spec's opening thresholds. A run whose start temperature was more than 1 degree above `T0` is marked `לחזור על ההרצה`. A value that is missing is printed as `לא נמדד`, never as 0.

- [ ] **Step 1:** Failing unit tests for `report.py`: thresholds applied as in the spec (2 points, 1 point, 2%, thermal above "light", memory 1.5x, slow frames); missing charge counter prints `לא נמדד`; a hot start is marked for repeat; the 983-photo time is `seconds per photo x 983`.
- [ ] **Step 2:** Run; fail.
- [ ] **Step 3:** Implement both scripts.
- [ ] **Step 4:** Tests pass. `bash -n tools/bench/sample.sh`.
- [ ] **Step 5:** Commit `chore: benchmark sampling and report scripts`.

### Task 6: Runs on the phone and the report (controller with the owner; not a subagent task)

- [ ] **Step 1: Probe.** Profile build of the `.dev` variant, `adb install -r` (keeps the test app's data). With the phone unplugged, check and write down: adb over Wi-Fi works; `dumpsys battery` shows a charge counter or not; the thermal status is readable; `adb shell` can list and write the app's external files directory (if not: the hold file is not used, the fixed 5-minute cool-down stands, and the export is taken from logcat between `SMYBENCH-BEGIN` and `SMYBENCH-END`).
- [ ] **Step 2: Phase 1.** Phone charged above 80%, unplugged, app in front. Start `sample.sh`; the owner long-presses the version label and taps `הריצו את שלב 1`. Eight runs; the first is about 9-10 minutes at today's speed, cool-downs of at least 5 minutes between them: about 2 hours. The phone is not used meanwhile.
- [ ] **Step 3: Marking.** The owner marks the disputed faces (at most 300).
- [ ] **Step 4: Best size.** Export, run `report.py`, and choose the smallest size that passes the thresholds (2048 if none does); the owner taps that size.
- [ ] **Step 5: Phase 2**, as step 2. Then marking of any new disputed faces, export, `report.py`.
- [ ] **Step 6: Report.** `docs/superpowers/reports/<date>-scan-speed-benchmark.md` in Hebrew: the generated tables, the recommended combination and why, the duplicate-skipping finding, what the data says about adaptive processing (spec stage F), what was not measured, and every deviation from this plan (runs repeated, channels that did not work). Check the file for anything that identifies a photo or a person before committing. Commit `docs: scan speed benchmark report`.
- [ ] **Step 7:** Present the report to the owner in short Hebrew. The owner chooses; stage C is planned after that.

## Self-review notes

- Spec stage A: settings object (Task 1), sample (Tasks 2, 3), a run and its records (Task 3), battery and heat (Task 5, Task 6 step 1), comparing faces and the owner's marking (Tasks 2, 3, 4), people (Task 3), entry (Task 4). Stage B: runs (Task 3 table, Task 6), several at once (Tasks 1, 3), duplicate simulation (Tasks 2, 3), thresholds and report (Tasks 5, 6).
- Deviation from the spec, stated: `pickSample` spreads runs over the years that have at least 25 photos; the spec says "over the gallery's years".
- Not covered here by design: spec stages C to F.
