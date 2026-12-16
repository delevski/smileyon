# Scan speed, stage C: the chosen combination in the product. Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A product scan analyses two photos at once and no longer uses the quick detection pass (the owner's choice, option A, 16 December 2026), as 0.12.1+20, on the dev variant only.

**Architecture:** `DetCfg.product` carries the chosen values. The scan loop of `AppState._scanAll` (`app/lib/main.dart`) keeps its single control loop (cancel, pause, hold, saves) and starts up to `par` analyses from it, each with its own detector slot. Time shown to the customer comes from the wall clock, because per-photo times overlap.

**Tech Stack:** Flutter 3.38.10, Dart, `google_mlkit_face_detection`, the existing `Analyzer`, `ScanJob`, `ScanCache`.

**Spec:** `docs/superpowers/specs/2026-12-12-scan-speed-background-design.md` (stage C). Measurements: `docs/superpowers/reports/2026-12-13-scan-speed-benchmark.md`, including the addendum of 16 December 2026.

## Decisions this plan rests on

Owner's: option A (`quickPass` off, `par` 2, 2048 px, accurate, `minFace` 0.02). Duplicate skipping is not part of option A and is not built.

Designer's calls, for the owner to correct:

1. **No re-analysis.** `kAnalysisVersion` (4) and `kFaceModelId` (`-a3`) stay. The report shows 0.0 to 0.1% of face pairs changing their "same person" answer between the settings, and vector similarity of 0.985 on average, so old and new records can be mixed. Cost: a photo that an earlier version settled with the quick pass keeps the faces it had (small faces behind a close one stay missing) until "סריקה מלאה מחדש".
2. **`DetCfg()` keeps its defaults** (quick pass on, `par` 1), so the benchmark's `ref-*` runs keep meaning "the 0.12.0 product". Only `DetCfg.product` changes.
3. **No memory or heat guard in this stage.** Two analyses at once peaked at about 1.15 GB PSS on large photos on the owner's phone (0.99 GB with one). A phone with little memory is stage F's subject; until then this is an open risk, stated in `CLAUDE.md`.
4. **Verification differs from the spec's wording** (needs the owner's approval with this plan). The spec asks for one reference run and one chosen run over the same planned photos through the benchmark. The phase 3 session of 16 December already ran both through the benchmark over the same 200 large photos, unplugged. What it did not cover is the product's own loop, so Task 3 measures one real scan in the dev app instead of building a planned-photos sample into the benchmark.

## Global Constraints

- Work only in the worktree `/Users/corphd/Desktop/Or codes projects/smileyon-scan-control`, branch `scan-speed`. No push, no merge, no Cloud Build, no release build, no deploy.
- Never run `flutter` inside the worktree. Tests run in the scratch project `/private/tmp/claude-501/s/669712574493/scratchpad/smy_fresh2`: copy `app/lib`, `app/test`, `app/assets`, `app/pubspec.yaml` into it, then `~/development/flutter/bin/flutter analyze` and `~/development/flutter/bin/flutter test`. Baseline: 423 pass, 27 skipped, 0 fail; `flutter analyze` 39 issues, none new allowed.
- No new package. No change to `app/patch.py`.
- UI text is Hebrew only; the exact strings are given in the tasks and are used verbatim.
- Tests use fictional data only. No photo, id, face or person of the owner's gallery enters a test, a log, the repo or the report.
- The files are dense (long lines, short identifiers, several statements per line): match the surrounding style, do not reformat.
- Version `0.12.1+20` in `app/pubspec.yaml` and `v0.12.1 (20)` in both version labels of `app/lib/main.dart`.
- Commit messages end with the `Co-Authored-By` line of the model that wrote the commit.

## Review Focus

1. **Pause with two analyses in flight.** Both finish and are stored before the cache is saved; nothing new starts until resume. (Task 2 test.)
2. **A hold (app to the background) with two in flight.** Both results are thrown away and both photos are analysed again; each is stored once and counted once in `ScanJob.d`. (Task 2 test.)
3. **Process killed mid-scan.** `ScanJob.d` never exceeds the number of stored or failed photos, and after a restart `jobTodo` returns exactly the photos not stored, including the two that were in flight. (Task 2 test.)
4. **One analysis throws or returns false while the other succeeds.** The failed one is recorded as failed, the other is stored; the scan goes on. (Task 2 test.)
5. **An odd number of photos, and a single photo.** The last photo runs alone and the scan ends. (Task 2 test.)

---

### Task 1: Product settings, time line, version

**Files:**
- Modify: `app/lib/analyzer.dart` (`DetCfg.product`, its doc comment)
- Modify: `app/lib/main.dart` (`scanTimeLine`, the two version labels)
- Modify: `app/pubspec.yaml` (version)
- Test: `app/test/detcfg_test.dart`, `app/test/scan_ui_test.dart` (where `scanTimeLine` is tested today)

**Interfaces:**
- Produces: `DetCfg.product == const DetCfg(quickPass: false, par: 2)`; `String scanTimeLine(ScanTiming t, {int? wallMs})`.

- [ ] **Step 1: Failing tests.**

```dart
test('the product analyses two photos at once without the quick pass', () {
  expect(DetCfg.product.quickPass, false); expect(DetCfg.product.par, 2);
  expect(DetCfg.product.px, 2048); expect(DetCfg.product.accurate, true); expect(DetCfg.product.minFace, 0.02);
  expect(const DetCfg().quickPass, true); expect(const DetCfg().par, 1); // the benchmark's reference stays the 0.12.0 product
});
test('scanTimeLine takes the total from the wall clock and leaves the quick pass out when it did not run', () {
  const t = (n: 200, quickN: 0, base: 20000, quick: 0, bigImg: 34000, bigDet: 298000, people: 54000);
  expect(scanTimeLine(t, wallMs: 203000), 'ניתוח 200 תמונות ארך 3:23 דקות, 1.0 שניות לתמונה\nזמן עבודה לתמונה: הכנה 0.1, תמונה גדולה 0.2, זיהוי מדויק 1.5, אנשים 0.3');
});
test('scanTimeLine keeps the quick pass when it ran, and falls back to the summed parts without a wall time', () {
  const t = (n: 100, quickN: 25, base: 10000, quick: 10000, bigImg: 20000, bigDet: 60000, people: 20000);
  expect(scanTimeLine(t), 'ניתוח 100 תמונות ארך 2:00 דקות, 1.2 שניות לתמונה\nזמן עבודה לתמונה: הכנה 0.1, זיהוי מהיר 0.1, תמונה גדולה 0.2, זיהוי מדויק 0.6, אנשים 0.2. 25 תמונות זוהו בשלב המהיר');
  expect(scanTimeLine((n: 0, quickN: 0, base: 0, quick: 0, bigImg: 0, bigDet: 0, people: 0), wallMs: 5000), '');
});
```

- [ ] **Step 2:** Run both test files; expect these three to fail.
- [ ] **Step 3:** Implement. `product` becomes `DetCfg(quickPass: false, par: 2)`; the constructor defaults do not change. `scanTimeLine`: total and seconds per photo from `wallMs` when given and positive, otherwise from the summed parts as today; the second line starts with `זמן עבודה לתמונה:` instead of `מתוכן:`; the `זיהוי מהיר` part and the `. N תמונות זוהו בשלב המהיר` ending appear only when `t.quick > 0 || t.quickN > 0`. Update existing tests of the old wording to the new one. Version `0.12.1+20` and `v0.12.1 (20)` (two labels).
- [ ] **Step 4:** Full `flutter test` and `flutter analyze` as in Global Constraints. Tests that pinned the quick pass as product behaviour through `Analyzer.analyze`'s default are changed to pass `cfg: const DetCfg()` explicitly when they test the quick pass, and say so in their name.
- [ ] **Step 5:** Commit: `perf(app): 0.12.1+20 product detection without the quick pass, par 2 in DetCfg.product; scan time line from the wall clock`.

### Task 2: Two analyses at once in the scan loop

**Files:**
- Modify: `app/lib/main.dart` (`AppState._scanAll`, `analyzeShot`, the `_detNote` line)
- Test: `app/test/scan_control_test.dart` (the scan loop's tests live there), other tests that override `analyzeShot`

**Interfaces:**
- Consumes: `DetCfg.product.par`, `scanTimeLine(t, wallMs:)`, `Analyzer.analyze(s, cfg:, slot:)`, `Analyzer.closeExtra()`.
- Produces: `@visibleForTesting Future<bool> analyzeShot(Shot s, {int slot = 0})` (calls `Analyzer.analyze(s, slot: slot)`); `@visibleForTesting int scanPar = DetCfg.product.par` on `AppState`.

- [ ] **Step 1: Failing tests** in `scan_control_test.dart`, with a test `AppState` whose `analyzeShot` is driven by `Completer`s per photo and records the slot and the number in flight. One test per line, each with `scanPar = 2` unless stated:
  - `never more than two analyses in flight, and the two use slots 0 and 1`: 5 photos; the highest in-flight count seen is 2; the set of slots seen is `{0, 1}`; no slot is used by two analyses at the same time.
  - `scanPar 1 behaves as before`: `scanPar = 1`, 3 photos; the highest in-flight count is 1 and every slot is 0.
  - `pause with two in flight`: pause while two are open; complete both; expect both stored, the cache save called after both were stored, and no third analysis started; resume; the remaining photos are analysed.
  - `hold with two in flight`: move the app to the background while two are open; complete both; return; expect both analysed again, each stored once, `job.d` equal to the number of photos at the end.
  - `cancel with two in flight`: cancel; complete both; expect both stored, no further analysis, `scanAll` false, the job file cleared.
  - `one fails while the other succeeds`: photo 1 returns false, photo 2 true; expect `failedIds` to hold photo 1 only, photo 2 stored, the scan continues to photo 3.
  - `one throws while the other succeeds`: as above with a throw.
  - `odd count and a single photo`: 3 photos, then 1 photo; both scans end with all photos stored.
  - `a killed scan resumes without the stored photos`: complete 3 of 6 with 2 more in flight, save the job as the loop does, drop the `AppState`; expect `job.d == 3` in the saved file and `jobTodo` of a fresh state over the same cache to hold exactly the 3 not stored.
  - `time left comes from the pace of finished photos`: 40 photos finishing in pairs every 1000 ms of the test clock; `eta` after 30 is `נשארה פחות מדקה` (10 left at 500 ms each), not the value a per-photo duration of 1000 ms would give for a longer list (add a second case: 200 left gives `נשארו בערך 2 דקות`).
- [ ] **Step 2:** Run the file; expect the new tests to fail (compile failure on `scanPar` and the `slot` parameter first).
- [ ] **Step 3: Implement** in `_scanAll`. The control loop stays one loop; replace the "one photo per turn" body with this shape (the pause block is today's block, unchanged, after the drain):

```
inflight = {}   // running analyses
redo = []       // photos whose analysis spanned a hold, analysed again first
free = [0 .. scanPar-1]   // detector slots not in use
loop:
  if _cancel: break
  if paused || held: await all of inflight; <today's pause block: save cache, faces, job; sleep; on wake keepAwake, resetTimeouts>; continue
  while inflight.length < scanPar and (redo not empty or next < todo.length):
    s = redo.removeFirst() if any, else todo[next++]; slot = free.removeLast(); h = _holdN
    start: ok = analyzeShot(s, slot: slot) (a throw counts as false); then, on the UI isolate, in one synchronous block:
      free.add(slot)
      if _holdN != h: resetTimeouts(); redo.add(s)            // not counted, not stored
      else: <today's store / failed bookkeeping for s>; j.d++; pace.add(now - lastDone); lastDone = now; progress, eta, notify (250 ms rule), saveDue as today
  if inflight is empty: break
  await the first of inflight to finish
after the loop: await all of inflight (a cancel keeps what was in flight, as today); await Analyzer.closeExtra()
```

  `pace` replaces `times` (last 30): the wall time between one finished photo and the next, so `etaLine` needs no change. `lastDone` is set to now at the start and after every pause block, so a pause is not counted as a slow photo. Active wall time `wallMs` is summed the same way (time between loop start or resume and each finished photo) and passed to `scanTimeLine(Analyzer.timing, wallMs: wallMs)`. `saveDue` sets `lastSave` before it awaits, as today, so two finishing photos do not both save. Update the doc comment of `_scanAll` for the new behaviour.
- [ ] **Step 4:** Full `flutter test` and `flutter analyze` as in Global Constraints. Every existing override of `analyzeShot` in tests gets the `slot` parameter; existing scan-loop tests that assume strict one-at-a-time order set `scanPar = 1` only where the order is what they test, and otherwise are adjusted to the new order.
- [ ] **Step 5:** `CLAUDE.md`: under "Scan speed", a paragraph for 0.12.1: what changed (no quick pass in the product, two analyses at once, the time line's new wording), the measured figures with their source (the report and its addendum; one phone, single runs), the designer's calls 1 to 3 above with their costs, and that nothing of the new loop has run on a phone yet.
- [ ] **Step 6:** Commit: `perf(app): the scan loop runs two analyses at once; time left and the time line follow the wall clock`.

### Task 3: On the phone (controller, with the owner)

Not for a subagent. Follows the owner's rule of 16 December 2026 in `CLAUDE.md` on `main`: no APK built for distribution and no Cloud Build; the phone is reached over Wireless Debugging with `flutter run`.

- [ ] **Step 1:** `flutter devices` lists the phone; otherwise give the owner the next pairing step only.
- [ ] **Step 2:** From the scratch build project (`.../scratchpad/smy_fresh`, `lib` and `pubspec.yaml` synced from the branch), `flutter run --profile -d <device>` (profile, because the measurement is a timing; this is the `.dev` app, the owner's data in it stays). The header shows `v0.12.1 (20)`.
- [ ] **Step 3:** Phone unplugged, `tools/bench/sample.sh` into a new CSV. The owner scans years that still have photos not analysed (the count is on the years screen). Read from the screen, by the owner or a screenshot the owner sends: the two lines of the time line under the picks, and any `זיהוי הפנים נכשל` line.
- [ ] **Step 4:** During that scan the owner pauses once and resumes, and sends the app to the background once and returns; expect the count to continue and no photo counted twice (the "נסרקו N מתוך M" row equals the job's total at the end).
- [ ] **Step 5:** Append to the report: seconds per photo of the real scan against the benchmark's 1.02 (large photos) and the 0.11.4 scan's 2.8, battery, temperature, thermal status, PSS; what was and was not checked. Update the `CLAUDE.md` paragraph of Task 2 with what ran on the phone. Commit.
- [ ] **Step 6:** Report to the owner in short Hebrew. Pushing, merging and any release build stay the owner's separate decisions.
