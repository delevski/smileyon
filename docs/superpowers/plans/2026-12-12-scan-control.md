# Scan on Request and Scan Control (stage 0 and app 0.12.0+19) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The app never scans by itself; a scan the customer confirmed can be paused, resumed, cancelled and continued after the app was closed, shows percent and time left, and keeps the screen on. Before that, the repo's server source is brought level with the deployed one.

**Architecture:** The existing scan loop in `AppState._scanAll` stays the only scan engine. A small persisted `ScanJob` (`scan_job.json`) records what was asked for; the to-do list of a run or a resume is always "the job's scope minus what the scan cache already has". Pause, hold (app in the background) and cancel are flags the loop checks between photos, all under the existing `OneRun` guard.

**Tech Stack:** Flutter 3.38.10 / Dart, `photo_manager` 3.12.0, new package `wakelock_plus` (exact pin), `flutter_test`. Server: plain Node `server.js`, Next.js static export.

**Spec:** `docs/superpowers/specs/2026-12-12-scan-control-albums-design.md` (sections "Stage 0" and "Stage 1"). Stages 2 (albums) and 3 (background report) get their own plans.

## Global Constraints

- Work on branch `scan-control`. No push, no Cloud Build run, no deploy, nothing written to the cloud project: each of those needs the owner's fresh approval and is outside this plan.
- The repo is public: no secret, token, keystore or real user data in any commit. Do not print secrets.
- Free tier only. Gemini caps (40 a day, 6 a minute) and `/api/rank` are not touched.
- UI text is Hebrew RTL only. English text in the UI is a bug.
- Test data is fictional and labelled as demo (`app/test/demo.dart`).
- No change to `Analyzer`, detection settings, `kAnalysisVersion`, `kFaceModelId`, `planScan`, `isScanned`, the failure and retry rules, ranking or the people flow.
- Match the dense style of the existing files (long lines, short identifiers, `///` doc comments that state behaviour).
- A new package is pinned to an exact version in `app/pubspec.yaml` (Cloud Build has no lockfile).
- Version `0.12.0+19` in `app/pubspec.yaml` and the same value in the app header label in `app/lib/main.dart`.
- Local checks run in a scratch Flutter project as CLAUDE.md "Commands" describes (`flutter create ...`, copy `lib/`, `test/`, `assets/`, `pubspec.yaml`, run `patch.py`, `flutter pub get`); it is called `$SCRATCH` below. Flutter is at `~/development/flutter/bin/flutter`.
- Device checks run on the local test variant (`SmileyON בדיקה`, application id suffix `.dev`) on the phone connected to the Mac, and are reported as checks of a debug build of a separate app with empty data: not the release APK and not an upgrade of real data. What was not seen is written down as not seen.
- Report to the owner in short Hebrew.

## Review Focus

Conditions the spec implies but does not spell out, most likely first. Each has a test in the task named.

1. `scan_job.json` cut short by a kill in the middle of a write, or holding an unknown mode: the app starts normally with no leftover scan, never crashes or shows "0 מתוך 0". (Task 2)
2. Resume when the gallery listing comes back empty or with "selected photos" access: the leftover job is kept and offered again, nothing is counted as finished. (Task 2, Task 5)
3. Fast double taps: pause then cancel, resume twice, start while a leftover job is shown: never two loops, never a stuck scan screen. (Task 5)
4. A scan whose to-do list is empty (everything already analysed): the confirmation says so, and confirming goes straight to ranking and leaves no job behind. (Task 4, Task 5)
5. `סריקה מלאה מחדש` or the people toggle while a scan is paused or left over: refused while the loop is alive; a leftover job is deleted by the reset. A resumed job uses the filter state stored in the job, not the toggle of the moment. (Task 5)

---

## File Structure

| File | Change | Responsibility |
|---|---|---|
| `server/server.js` | replace | deployed source (stage 0) |
| `app/lib/cache.dart` | add | `ScanJob`, `ScanJobFile`, `jobTodo`, `saveDue` (pure, unit tested) |
| `app/lib/scan_ui.dart` | create | `etaLine`, `pctLine`, `countLine` (pure text), unit tested |
| `app/lib/main.dart` | modify | `AppState` scan control; years screen actions, confirmation sheet, leftover card, scan screen |
| `app/pubspec.yaml` | modify | `wakelock_plus`, version |
| `app/test/job_test.dart` | create | job file and to-do planning |
| `app/test/scan_ui_test.dart` | create | text functions |
| `app/test/scan_control_test.dart` | create | `AppState` control flow with a fake analyser |
| `app/test/redesign_test.dart`, `app/test/demo.dart` | modify | follow the removed automatic run and the new screen |
| `CLAUDE.md` | modify | state of 0.12.0, server parity |

---

### Task 0: Base commit of the other session's work

**Files:** `app/patch.py`, `CLAUDE.md` (uncommitted changes made by another session on 12 December 2026: the local test variant).

- [ ] **Step 1:** Ask the owner whether the other session has finished with these two files. Do not continue before a yes.
- [ ] **Step 2:** Read `git diff app/patch.py CLAUDE.md` in full. Expected: `patch.py` adds the `.dev` debug/profile variant and the `smyLabel` placeholder; `CLAUDE.md` describes it. Anything else: stop and report.
- [ ] **Step 3:** Commit exactly those two files as one commit, `chore(app): local test variant (.dev, "SmileyON בדיקה") for debug and profile builds`.
- [ ] **Step 4:** `git status -s` shows only `?? server/tsconfig.tsbuildinfo`.

### Task 1: Server source parity (stage 0)

**Files:**
- Modify: `server/server.js`
- Modify: `CLAUDE.md` (sections "Repo state versus what is deployed", "Known mismatches between app and server", `server.js` request routing)

- [ ] **Step 1: Confirm which archive is live.** `gcloud run revisions describe smileyon-00012-9cs --region us-central1 --project <PID from server.js>` (read-only) and note the source or image reference; `gcloud run services describe smileyon ...` shows which revision serves traffic. If the serving revision is not `smileyon-00012-9cs`, use the archive of the serving revision and say so.
- [ ] **Step 2: Fetch.** Download the matching zip from `gs://run-sources-<PID>-us-central1/services/smileyon/` (expected: the newest, 68,705 bytes, 30 November 2026 15:44 UTC) into a new empty directory under the session scratchpad, unzip there. Read-only.
- [ ] **Step 3: Compare every file** of the archive with `server/` (skip `node_modules`, `out`, `.next`). Expected: only `server.js` differs (163 lines against 159). Any other difference: list it and copy it too.
- [ ] **Step 4: Read the whole diff** of `server.js`. Check the new file for anything that must not be public: keys, tokens, client secrets, e-mail addresses, real user data. Expected: none (secrets come from the environment). If found: stop, report to the owner, commit nothing.
- [ ] **Step 5:** Copy `server.js` over `server/server.js`.
- [ ] **Step 6: Verify.** In `server/`: `node --check server.js` exits 0; `npx tsc --noEmit` exits 0; `npx next build` ends without errors. `grep -c "api/up/list\|api/handoff" server.js` is at least 2.
- [ ] **Step 7: CLAUDE.md.** Replace "Known mismatches" with what the diff shows (the routes now present: `/api/up/list`, `/api/handoff`, `/auth/handoff`, `/album`, `img=1`), add the four routes to the routing section, and state that the repo's `server.js` equals the source of the serving revision as of the date checked, with the revision name.
- [ ] **Step 8: Commit** `server/server.js` and `CLAUDE.md`: `chore(server): server.js as deployed in revision <name>`. No deploy.

### Task 2: Scan job file and to-do planning

**Files:**
- Modify: `app/lib/cache.dart` (append after `countNew`)
- Test: `app/test/job_test.dart`

**Interfaces:**
- Produces:

```dart
/// The scan the customer asked for. m: 'all' | 'years'. y: years. f: people filter on at start. ids: planned ids ('years' only).
/// n: photos planned at start. d: photos of the job finished (analysed or failed). st: 'run' | 'pause'. t: start, seconds.
class ScanJob {
  String m; List<int> y; bool f; List<String> ids; int n; int d; String st; int t;
  ScanJob({required this.m, required this.y, required this.f, List<String>? ids, required this.n, this.d = 0, this.st = 'run', required this.t});
  Map<String, dynamic> toJson();
  /// null for anything that is not a well-formed job (not a map, unknown m, wrong types, negative n or d).
  static ScanJob? fromJson(Object? o);
}
/// scan_job.json: temp file then rename, writes one after the other (as ScanCache.save).
class ScanJobFile {
  ScanJobFile(this.path); final String path;
  Future<ScanJob?> load();          // null when missing, unreadable or malformed; never throws
  Future<void> save(ScanJob j);     // never throws
  Future<void> clear();             // deletes the file; never throws
}
typedef JobPhoto = ({String id, int year, int created});
/// Ids still to analyse. 'all': every gallery photo not scanned, newest first. 'years': the job's ids that are in the gallery and not scanned, in the job's order.
List<String> jobTodo(ScanJob j, {required List<JobPhoto> gallery, required Set<String> scanned});
/// Cache and job are saved when 20 seconds passed since the last save.
bool saveDue(int nowMs, int lastMs) => nowMs - lastMs >= 20000;
```

- [ ] **Step 1: Write the failing tests** in `app/test/job_test.dart` (temp directory per test, as `flow_test.dart` does):

```dart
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
```

- [ ] **Step 2:** In `$SCRATCH`: `flutter test test/job_test.dart`. Expected: compile failure, `ScanJob` not defined.
- [ ] **Step 3: Implement** the block above in `app/lib/cache.dart`. `ScanJobFile` copies the temp-file-then-rename and `_pending` chaining of `ScanCache.save`/`_write`. JSON keys are the field names.
- [ ] **Step 4:** `flutter test test/job_test.dart`: all pass. `flutter analyze`: no new issues.
- [ ] **Step 5: Commit** `feat(app): scan job file and to-do planning for a resumable scan`.

### Task 3: Progress texts

**Files:**
- Create: `app/lib/scan_ui.dart`
- Test: `app/test/scan_ui_test.dart`

**Interfaces:**
- Produces:

```dart
/// 'נותחו 1,768 מתוך 5,200 תמונות' (thousands separated by a comma).
String countLine(int done, int total);
/// Whole percent 0..100; 0 when total is 0.
int pct(int done, int total);
/// Time left from the wall times (ms) of the last photos, at most the last 30 used. '' when fewer than 20 photos were analysed in this run,
/// when nothing is left, or when the mean is not positive.
String etaLine(List<int> lastMs, int left, int doneThisRun);
```

Exact copy of `etaLine` by remaining seconds `s` = mean x left / 1000: `s < 60` gives `נשארה פחות מדקה`; `s < 90` gives `נשארה בערך דקה`; under 120 minutes gives `נשארו בערך N דקות` with N = seconds rounded to minutes; otherwise `נשארו בערך N שעות` with N = minutes rounded to hours.

- [ ] **Step 1: Write the failing tests:**

```dart
test('countLine', () { expect(countLine(1768, 5200), 'נותחו 1,768 מתוך 5,200 תמונות'); expect(countLine(0, 12), 'נותחו 0 מתוך 12 תמונות'); });
test('pct', () { expect(pct(1768, 5200), 34); expect(pct(0, 0), 0); expect(pct(7, 5), 100); });
test('etaLine waits for 20 photos of this run', () { expect(etaLine(List.filled(19, 1000), 100, 19), ''); });
test('etaLine values', () {
  final s = List.filled(30, 1000); // one second a photo
  expect(etaLine(s, 30, 30), 'נשארה פחות מדקה');
  expect(etaLine(s, 70, 30), 'נשארה בערך דקה');
  expect(etaLine(s, 2880, 30), 'נשארו בערך 48 דקות');
  expect(etaLine(s, 3 * 3600, 30), 'נשארו בערך 3 שעות');
});
test('etaLine uses only the last 30 photos', () { expect(etaLine([...List.filled(50, 60000), ...List.filled(30, 1000)], 600, 80), 'נשארו בערך 10 דקות'); });
test('etaLine is empty when nothing is left or the clock went backwards', () { expect(etaLine(List.filled(30, 1000), 0, 30), ''); expect(etaLine(List.filled(30, -5), 100, 30), ''); });
```

- [ ] **Step 2:** `flutter test test/scan_ui_test.dart`: fails, functions not defined.
- [ ] **Step 3: Implement** the three functions in `app/lib/scan_ui.dart` (no imports beyond `dart:core`).
- [ ] **Step 4:** tests pass; `flutter analyze` clean.
- [ ] **Step 5: Commit** `feat(app): progress and time-left texts for the scan screen`.

### Task 4: No automatic scan; two scan actions behind a confirmation

**Files:**
- Modify: `app/lib/main.dart` (`loadYears` near line 259; `scan`, `scanMore`, `_filtering`, `autoRun`, `_autoRun`, `autoMode`, `perYear` near lines 378-457; years screen near line 998)
- Modify: `app/test/demo.dart`, `app/test/redesign_test.dart` (every use of `autoRun`, `autoMode`, `סריקה אוטומטית של כל הגלריה`, `התחל ניתוח ידני`)
- Test: `app/test/scan_control_test.dart`

**Interfaces:**
- Consumes: `ScanJob`, `ScanJobFile`, `jobTodo` (Task 2).
- Produces (in `AppState`):

```dart
ScanJobFile? jobFile; ScanJob? job;          // job != null while a scan runs, is paused, or was left unfinished
/// What a scan of [mode] ('all' | 'years') would do now: photos to analyse and photos of that scope already scanned.
({int todo, int skipped}) scanPreview(String mode);
/// Starts a confirmed scan of [mode]. Refused while busy, listing, a run holds the guard, or a job exists.
Future<void> startScan(String mode);
```

Behaviour:
- `loadYears` ends after `rescorePicks(); notifyListeners();`: the `autoDone` read and the `_autoRun()` call are deleted. `autoRun`, `_autoRun` and `autoMode` are deleted; `_filtering` becomes `job?.f ?? usePeople`; the fixed 300-per-year of the automatic run goes away.
- `startScan('years')` re-lists (`_relistShown`), plans with `planScan` per chosen year as today (120, or 300 when the filter is on), builds `ScanJob(m: 'years', y: chosenYears, f: usePeople, ids: planned, n: planned.length, t: nowSec())`. `startScan('all')` sets `chosenYears` to every year of the gallery and builds `ScanJob(m: 'all', ..., n: jobTodo(...).length)`. The job is saved, then the scan runs under `_job` (Task 5 changes the loop; in this task the loop still takes its list from the job through `jobTodo` and deletes the job file when the loop ends).
- `scan()` and `scanMore()` become `startScan('years')` (taps on `עדכנו` and `סרקו עוד` start without the sheet).
- `jobFile` is created where the cache is created (same directory, `scan_job.json`) and `job` is loaded there; both stay null in widget tests without a path.
- Years screen: the two buttons become `BrandButton('סריקת כל הגלריה', key: ValueKey('scan-all'))` and `BrandButton('סריקת השנים שנבחרו', ghost: true, key: ValueKey('scan-years'))`, disabled as today (`busy`, empty gallery, no chosen year for the second) and also while `job != null`. Each opens a bottom sheet (existing sheet style) with: title (`סריקת כל הגלריה` / `סריקת השנים שנבחרו`); `ינותחו N תמונות` from `scanPreview`; when `skipped > 0`, `M תמונות כבר נותחו ולא ינותחו שוב`; for `all`, `סריקה של כל הגלריה יכולה לקחת זמן רב. אפשר להשהות ולהמשיך בכל רגע.`; when `todo == 0`, `כל התמונות כבר נותחו. הבחירה תיעשה מהן.` instead of the count; buttons `התחילו` (`ValueKey('scan-go')`, calls `startScan`) and `ביטול`.

- [ ] **Step 1: Write the failing tests** in `app/test/scan_control_test.dart`. Build a small test double `ScanState extends AppState` in this file: it overrides `analyzeShot` (added in Task 5; in this task override `scanAll` to record the call), sets `ready = true`, and fills `all`, `yearCounts`, `chosenYears` from `demoShot`.

```dart
test('loadYears on a first start runs no scan', () async {
  // AppState with a gallery of demo shots, no picks, no autoDone flag (SharedPreferences.setMockInitialValues({}))
  await st.loadYearsFrom(demoGallery); // see step 3: the listing seam
  expect(st.stage, Stage.years); expect(st.calls, isNot(contains('scanAll'))); expect(st.job, isNull);
});
test('scanPreview counts to-do and skipped', () {
  // 6 demo shots of 2024, 2 with cache records
  expect(st.scanPreview('all'), (todo: 4, skipped: 2));
});
test('startScan("years") stores the planned ids, startScan("all") stores none and takes every year', () async { ... expect(job.m, 'years'); expect(job.ids.length, job.n); ... expect(st.chosenYears, st.yearCounts.keys.toSet()); });
test('startScan is refused while a job exists', () async { st.job = ScanJob(m: 'all', y: [2024], f: false, n: 1, t: 1); await st.startScan('years'); expect(st.calls, isEmpty); });
testWidgets('the years screen has two scan actions and each asks before it starts', (t) async {
  // pump the app with DemoState on Stage.years
  expect(find.text('סריקה אוטומטית של כל הגלריה'), findsNothing);
  await t.tap(find.byKey(const ValueKey('scan-all'))); await t.pumpAndSettle();
  expect(st.calls, isNot(contains('startScan')));
  await t.tap(find.byKey(const ValueKey('scan-go'))); await t.pumpAndSettle();
  expect(st.calls, contains('startScan:all'));
});
testWidgets('nothing to analyse: the sheet says so', (t) async { ... expect(find.text('כל התמונות כבר נותחו. הבחירה תיעשה מהן.'), findsOneWidget); });
```

- [ ] **Step 2:** `flutter test test/scan_control_test.dart`: fails (members not defined).
- [ ] **Step 3: Implement** as described. For the first test add a listing seam: `@visibleForTesting Future<List<Shot>> listGallery() => Analyzer.list();` used by `loadYears` and `_relist`, and a permission seam `@visibleForTesting Future<({bool access, bool full})> askGallery()` wrapping `PhotoManager.requestPermissionExtend`; the test double overrides both (the test's `loadYearsFrom` sets the double's listing and calls `loadYears`). `DemoState` gains `@override Future<void> startScan(String m) async => calls.add('startScan:$m');` and loses `autoRun`.
- [ ] **Step 4: Update the existing tests** that used the automatic run (`redesign_test.dart` lines near 208, 470-485, 912): the tap test now taps `scan-all` then `scan-go` and expects `startScan:all`; the two `autoRun` behaviour tests are deleted (their subject is gone); the layout test measures against `סריקת כל הגלריה`. Goldens of the years screen are regenerated with `--update-goldens` and looked at.
- [ ] **Step 5:** `flutter test`: everything passes. `flutter analyze`: clean. `grep -n "autoRun\|autoMode\|autoDone" -r lib test` prints nothing.
- [ ] **Step 6: Commit** `feat(app): no automatic scan; whole gallery or chosen years, each behind a confirmation`.

### Task 5: Pause, resume, cancel, hold, checkpoint, screen on

**Files:**
- Modify: `app/lib/main.dart` (`_scanAll` near lines 410-441, `resetCache`, the `AppLifecycleListener` near line 179, `init`)
- Modify: `app/pubspec.yaml` (`wakelock_plus`)
- Test: `app/test/scan_control_test.dart`

**Interfaces:**
- Consumes: `ScanJob`, `ScanJobFile`, `jobTodo`, `saveDue` (Task 2); `etaLine` (Task 3); `job`, `jobFile`, `startScan` (Task 4).
- Produces (in `AppState`):

```dart
bool paused = false;            // the customer paused
bool held = false;              // the app is in the background
String eta = '';                // etaLine of the running scan, '' when paused or held
int get scanDone;               // job.d, 0 without a job
int get scanLeft;               // photos of the job still to analyse (last computed to-do length minus finished in this run)
bool get jobLeftover;           // job != null and no loop alive: the card on the years screen
void pauseScan();               // no effect unless a loop is alive and not paused
void resumeScan();              // continues a paused loop
Future<void> continueJob();     // leftover job: re-lists the gallery, then runs the loop on what is left
Future<void> cancelScan();      // a live loop or a leftover job
@visibleForTesting Future<bool> analyzeShot(Shot s) => Analyzer.analyze(s);
@visibleForTesting Future<void> keepAwake(bool on);   // wakelock_plus, errors swallowed (no plugin in tests)
@visibleForTesting int nowMs() => DateTime.now().millisecondsSinceEpoch;
void onLifecycle(AppLifecycleState s);                 // paused/hidden/detached: hold; resumed: release the hold
```

Loop rules (the body of `_scanAll` between planning and grouping):
- The to-do list is `jobTodo(job, gallery: all, scanned: _plan())` mapped to Shots. `job.n` is set to `job.d + todo.length` whenever the list is built (photos that left the gallery lower it).
- Before each photo, in this order: cancelled, leave the loop; `paused || held`, then save cache, faces and job (`st: 'pause'` when paused), `keepAwake(false)`, set `eta = ''`, wait for a `Completer` that `resumeScan`, a released hold or `cancelScan` completes; after the wait `keepAwake(true)` unless cancelled, and `Analyzer.newScan()`.
- A hold counter is read before `analyzeShot` and again after: when it changed, the result is thrown away (not stored, not counted as failed, `job.d` not raised) and the same photo is analysed again.
- After each photo: `job.d++`; the wall time goes into a list of the last 30; `eta = etaLine(...)`; `msg = countLine(job.d, job.n)`; `prog = job.d / job.n`; `notifyListeners()` at most once every 250 ms (`nowMs`), and always for the last photo.
- When `saveDue(nowMs(), lastSave)`: `await c.save()`, `unawaited(fs.save(kFaceModelId))` when people are ready, `await jobFile.save(job)`. The `% 50` and `% 200` saves are removed.
- `keepAwake(true)` before the first photo; `keepAwake(false)` in a `finally` around the loop.
- Normal end: the existing bookkeeping (failure records, `since`, grouping, saves), then `jobFile.clear(); job = null;`, then the people step or ranking as today.
- Cancel: the same bookkeeping and saves, `jobFile.clear(); job = null; paused = false;`, `stage = results.isNotEmpty ? Stage.results : Stage.years`, `msg = ''`, no ranking; `_scanAll` returns false.
- A throw: as today (`הסריקה נכשלה, נסו שוב`), and the job is kept so the card offers to continue.
- `continueJob`: refused while busy, listing or a run holds the guard. Re-lists; when the gallery is empty or access is not full-or-limited-with-photos, keeps the job and sets `msg = 'אין גישה לתמונות כרגע. הסריקה שלא הסתיימה נשמרה.'`. Otherwise sets `chosenYears` to `job.y` that the gallery still has, `job.st = 'run'`, and runs `_scanAll` under `_job`. The people filter of the run is `job.f`.
- `cancelScan` with a leftover job (no loop): clears the file, `job = null`, notifies.
- `resetCache` also clears the job file and `job`; it stays refused while a loop is alive (the guard is held during a pause too).
- `init` loads `job` from `jobFile`; a loaded job with `st: 'run'` is treated like `pause` (leftover). Nothing starts.
- `AppLifecycleListener` passes every state to `onLifecycle`, and `onResume` keeps its existing work.
- `wakelock_plus`: in `$SCRATCH` run `flutter pub add wakelock_plus`, read the resolved version from `pubspec.lock`, and write it as an exact version (no caret) in `app/pubspec.yaml`. If it does not resolve with Flutter 3.38.10, take the newest version that does and say which.

- [ ] **Step 1: Write the failing tests** (the `ScanState` double overrides `analyzeShot` with a scripted fake: a list of `Completer<bool>` the test completes one by one, `keepAwake` recording its arguments, `nowMs` returning a test clock; cache and job file in a temp directory; 6 demo shots of 2024):

```dart
test('pause takes effect after the photo in work, saves, releases the screen; resume continues without repeating a photo', () async {
  final run = st.startScan('all'); await tick(); st.finish(0); await tick();        // photo 0 done
  st.pauseScan(); st.finish(1); await tick();                                      // photo 1 was in work
  expect(st.paused, isTrue); expect(st.analysed, [0, 1]); expect((await st.jobFile!.load())!.st, 'pause'); expect((await st.jobFile!.load())!.d, 2);
  expect(st.awake.last, isFalse); expect(st.eta, '');
  st.resumeScan(); for (var i = 2; i < 6; i++) { await tick(); st.finish(i); } await run;
  expect(st.analysed, [0, 1, 2, 3, 4, 5]); expect(st.job, isNull); expect(await st.jobFile!.load(), isNull);
});
test('cancel keeps what was analysed, deletes the job, does not rank', () async { ... expect(st.rankCalls, 0); expect(st.stage, Stage.years); expect(st.cache!.shotIds.length, 2); expect(st.job, isNull); });
test('cancel from the results goes back to the picks', () async { ... expect(st.stage, Stage.results); });
test('a photo in flight across a background period is not stored and is analysed again', () async {
  final run = st.startScan('all'); await tick();
  st.onLifecycle(AppLifecycleState.paused); st.fail(0); await tick();               // result arrives while held
  expect(st.cache!.shotIds, isEmpty); expect(st.failedNow, isEmpty); expect(st.job!.d, 0);
  st.onLifecycle(AppLifecycleState.resumed); await tick(); st.finish(0); ...
  expect(st.analysed.first, 0); expect(st.analysed.where((i) => i == 0).length, 1);
});
test('a hold does not release a pause the customer asked for', () async { ... st.pauseScan(); st.onLifecycle(paused); st.onLifecycle(resumed); await tick(); expect(st.paused, isTrue); expect(st.inFlight, isNull); });
test('cache and job are saved when 20 seconds passed, not per 50 photos', () async { ... st.clock += 20000; st.finish(2); await tick(); expect((await st.jobFile!.load())!.d, 3); });
test('a job left by a killed process is offered, not started; continueJob analyses only what is left', () async {
  // cache with photos 0..2 analysed, job file {m: all, d: 3, n: 6, st: run}; a fresh AppState.init
  expect(st2.jobLeftover, isTrue); expect(st2.inFlight, isNull); expect(st2.stage, isNot(Stage.scanning));
  final run = st2.continueJob(); ... expect(st2.analysed, [3, 4, 5]);
});
test('continueJob with an empty gallery listing keeps the job', () async { ... expect(st.job, isNotNull); expect(st.msg, 'אין גישה לתמונות כרגע. הסריקה שלא הסתיימה נשמרה.'); });
test('double taps: pause then cancel, resume twice, start during a leftover job', () async { ... expect(st.maxInFlight, 1); expect(st.stage, isNot(Stage.scanning)); });
test('an empty to-do goes straight to ranking and leaves no job', () async { ... expect(st.rankCalls, 1); expect(await st.jobFile!.load(), isNull); });
test('reset is refused during a pause and deletes a leftover job', () async { ... });
test('a resumed job uses its own filter flag, not the toggle of the moment', () async { ... });
test('the screen lock is released on every exit: end, pause, cancel, throw', () async { ... expect(st.awake.last, isFalse); });
test('a 30 s detection timeout streak of an earlier run does not skip a resumed run', () async { ... expect(st.newScanCalls, 2); }); // seam: @visibleForTesting void newScan() => Analyzer.newScan();
```

Every `...` above is setup and completion of the scripted fake in the same manner as the first test; each test asserts exactly the expectations written.

- [ ] **Step 2:** `flutter test test/scan_control_test.dart`: the new tests fail.
- [ ] **Step 3: Add `wakelock_plus`** as described and implement the members and the loop rules.
- [ ] **Step 4:** `flutter test`: everything passes, including `flow_test.dart` and `redesign_test.dart` untouched by this task. `flutter analyze`: clean.
- [ ] **Step 4a: Measure the save of a large cache.** Add to `app/test/cache_test.dart` a test that fills a `ScanCache` with 20,000 fictional records (`demoShot(i, 2010 + i % 15).toRec()`) and prints the time the JSON encoding of one save takes on the test machine (a `Stopwatch` around the encoding part; the test asserts only that the file loads back with 20,000 records). If the encoding takes over 100 ms here (a phone is slower), move the encoding of `ScanCache._write` into `Isolate.run` and run the cache tests again; otherwise leave `_write` as it is. Write the measured number and the decision into the commit message.
- [ ] **Step 5: Commit** `feat(app): pause, resume and cancel a scan; checkpoint every 20 s; scan continues after a restart; screen stays on`.

### Task 6: Scan screen and the leftover card

**Files:**
- Modify: `app/lib/main.dart` (`_progress` near line 1038, `_years` near line 947)
- Modify: `app/test/demo.dart` (demo values for `job`, `paused`, `eta`)
- Test: `app/test/scan_control_test.dart` (widget tests), `app/test/shots_test.dart` (two new screenshots: scanning, paused)

**Interfaces:**
- Consumes: `job`, `paused`, `held`, `eta`, `scanDone`, `jobLeftover`, `pauseScan`, `resumeScan`, `continueJob`, `cancelScan` (Tasks 4-5); `countLine`, `pct` (Task 3).

Screen rules:
- While `stage == Stage.scanning`, `_progress` shows, in the existing dark style: the title `סורקים את הגלריה` (`הסריקה מושהית` when paused); the bar with `pct` and the number `NN%` (`ValueKey('scan-pct')`); `countLine(job.d, job.n)`; `eta` when not empty (`ValueKey('scan-eta')`); two buttons, `השהיה` (`ValueKey('scan-pause')`) or `המשך` (`ValueKey('scan-resume')`) when paused, and `ביטול` (`ValueKey('scan-cancel')`); the line `המסך נשאר דולק בזמן הסריקה`, not shown while paused. The existing step list of the ranking stage is unchanged.
- `ביטול` opens a confirmation dialog: `לבטל את הסריקה? התמונות שכבר נותחו נשמרות.` with `ביטול הסריקה` (calls `cancelScan`) and `המשיכו לסרוק`.
- Years screen, when `jobLeftover`: a card at the top (`ValueKey('job-card')`): `סריקה שלא הסתיימה`, `countLine(job.d, job.n)`, buttons `המשיכו` (`ValueKey('job-resume')`, `continueJob`) and `בטלו` (`ValueKey('job-drop')`, same confirmation, then `cancelScan`). The two scan actions are disabled while it shows, with the line `יש סריקה שלא הסתיימה. המשיכו או בטלו אותה כדי להתחיל סריקה אחרת.`
- No build method walks `st.all` per frame for these widgets (they read `job` and the cached counters only).

- [ ] **Step 1: Write the failing widget tests:**

```dart
testWidgets('scanning: percent, counts, time left, pause and cancel', (t) async {
  // DemoState: stage scanning, job n 5200 d 1768, eta 'נשארו בערך 48 דקות'
  expect(find.text('34%'), findsOneWidget); expect(find.text('נותחו 1,768 מתוך 5,200 תמונות'), findsOneWidget); expect(find.text('נשארו בערך 48 דקות'), findsOneWidget);
  await t.tap(find.byKey(const ValueKey('scan-pause'))); expect(st.calls, contains('pauseScan'));
});
testWidgets('paused: title, resume, no time left, no screen-on line', (t) async { ... expect(find.text('הסריקה מושהית'), findsOneWidget); expect(find.byKey(const ValueKey('scan-eta')), findsNothing); expect(find.text('המסך נשאר דולק בזמן הסריקה'), findsNothing); });
testWidgets('cancel asks first', (t) async { await t.tap(find.byKey(const ValueKey('scan-cancel'))); await t.pumpAndSettle(); expect(st.calls, isNot(contains('cancelScan'))); await t.tap(find.text('ביטול הסריקה')); await t.pumpAndSettle(); expect(st.calls, contains('cancelScan')); });
testWidgets('a leftover job shows the card and disables the scan actions', (t) async { ... expect(find.byKey(const ValueKey('job-card')), findsOneWidget); await t.tap(find.byKey(const ValueKey('scan-all'))); await t.pumpAndSettle(); expect(find.byKey(const ValueKey('scan-go')), findsNothing); await t.tap(find.byKey(const ValueKey('job-resume'))); expect(st.calls, contains('continueJob')); });
testWidgets('no Latin letters on the scan screen and the leftover card', (t) async { ... }); // same check the redesign tests use for Hebrew-only screens
```

- [ ] **Step 2:** tests fail.
- [ ] **Step 3: Implement** the widgets; `DemoState` overrides `pauseScan`, `resumeScan`, `continueJob`, `cancelScan` to record their names.
- [ ] **Step 4:** `flutter test`: all pass. `flutter test --update-goldens test/shots_test.dart`, then open the two new screenshots and the years screenshot and check: Hebrew only, nothing clipped at 360 px width, buttons reachable.
- [ ] **Step 5: Commit** `feat(app): scan screen with percent, time left, pause and cancel; card for an unfinished scan`.

### Task 7: Version, documentation, full verification

**Files:**
- Modify: `app/pubspec.yaml` (`version: 0.12.0+19`), `app/lib/main.dart` (header label), `CLAUDE.md`

- [ ] **Step 1:** Set the version in both places; a test that reads the header label, if one exists, is updated to `0.12.0`.
- [ ] **Step 2: CLAUDE.md:** "Repo state" (branch `scan-control` at 0.12.0+19: local, unpushed, not built in Cloud Build); the Flutter app section (no automatic run, the two scan actions and the sheet, `scan_job.json`, pause/hold/cancel rules, saves every 20 s, `wakelock_plus` pin and why it is exact); "Scan cache" (the `% 50` and `% 200` sentences replaced); what is untested on a device after step 4.
- [ ] **Step 3: Full local run** in a fresh `$SCRATCH`: `flutter pub get`, `flutter analyze` (no issues), `flutter test` (all pass; record the count).
- [ ] **Step 4: Device hand checks** on the connected phone with the local test variant (`flutter run --debug` from `$SCRATCH` after `patch.py`; first confirm `adb devices` lists the phone, and if it does not, stop and tell the owner). Write down for each line "seen", "not seen" or "not checked", with the numbers:
  1. Fresh install: after `בואו נתחיל` and the permission, the years screen waits; nothing is analysed.
  2. `סריקת כל הגלריה`: the sheet shows the count; `התחילו` starts; percent and counts move; the time-left line appears after 20 photos.
  3. The screen does not turn off for at least two minutes past the phone's screen timeout while scanning, and does turn off when paused.
  4. `השהיה` then `המשך`: the count continues from the same number.
  5. Home button mid-scan, 30 seconds away, back: the scan continues; no `זיהוי הפנים נכשל` line caused by it at the end.
  6. Swipe the app away mid-scan, open again: the card shows the count; `המשיכו` continues from it.
  7. `ביטול`: back on the years screen; a new `סריקת כל הגלריה` sheet shows the already-analysed photos as skipped.
  8. The other tabs respond while a scan runs.
  9. The timing line under the picks after a finished scan: copy its numbers into the report (mean per photo and its parts).
- [ ] **Step 5: Commit** `chore(app): 0.12.0+19; CLAUDE.md for scan on request and scan control`.
- [ ] **Step 6: Report to the owner in short Hebrew:** what was built, test count, the device lines with their results, what stays untested (release build, upgrade over real data), and that push, Cloud Build and merge each wait for their approval.
