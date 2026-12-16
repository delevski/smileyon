# Scan speed, durable checkpoint and background scan: design

Date: 12 December 2026. Status: waiting for the owner's approval.
Follows `2026-12-12-scan-control-albums-design.md`. It changes that document's order: albums (its stage 2) move after this work, and its stage 3 (background feasibility) is replaced by stage E below.

## Why

The owner's phone (Samsung SM_S942B), release 0.11.4, one scan: 983 photos in 45:16, 2.8 s per photo. Per photo, averaged over all 983: preparation 0.2, quick detection 0.2, large image 0.2, accurate detection 2.1, people 0.1. The quick pass settled 212 photos (22%); the other 771 paid about 2.7 s each for accurate detection, about 34 of the 45 minutes. In 0.12.0 the scan also stops whenever the app leaves the foreground (seen on the phone on 12 December: held at 52 of 904 for as long as another app was in front).

The owner wants the scan to be much shorter without a material loss in people recognition or in the experience, and to go on while the phone is used for other things. Every change must be measured on the same photos before and after, in the test environment only, and a comparison report comes before anything goes to production.

## Goals

1. A benchmark that runs different analysis settings on one fixed set of the owner's photos and reports time, faces found, missed faces, false detections, people grouping, memory, battery, temperature and UI smoothness.
2. Measured answers on: skipping near-duplicates before accurate detection, detection image size, detector settings, and running several analyses at once.
3. The best measured combination applied to the product, chosen by the owner from the report.
4. A checkpoint proven on the phone against: app swiped away, force stop, crash, phone reboot. No analysed photo is analysed again without need.
5. Android: the scan continues with the app in the background or the screen off. iOS: a written proposal.
6. Adaptive processing (device strength, memory, temperature): examined with the benchmark data, built only as far as the data justifies.

## Non-goals

- Albums (next project, after this one).
- An iOS build. No Apple developer account exists; iOS gets a proposal only.
- A new face detector or face model. Only settings of the existing ML Kit detector and the flow around it change.
- Changes to the server, to ranking or to the Gemini calls.

## Anti-goals

- A faster scan that silently finds fewer of the people the customer cares about.
- Numbers in the report that were estimated and not measured, or measured on different photos per setting.
- Benchmark code or screens reachable in the release build.
- Any photo, face crop, embedding or person identity leaving the phone, including towards the developer's Mac.
- A release build, push, Cloud Build run or deploy without the owner's fresh approval.

## Constraints

- Hard rules of `CLAUDE.md` apply (no spend, public repo, secrets, Hebrew RTL UI also on dev-only screens, honesty about what is untested).
- All device work uses the local `.dev` variant (`app.smileyon.smileyon_app.dev`), profile build for every timing.
- There is no `android/` directory in the repo: native configuration goes through `app/patch.py`.
- Cloud Build has no lockfile: every new package is pinned to an exact version.
- The phone is the only test device. Results describe that one phone; the report says so.

## Approaches considered (for the benchmark)

1. **A dev-only benchmark screen inside the app (chosen).** It runs the real `Analyzer.analyze` with a settings object, in the real process, with the real gallery permission. It exists only when `kReleaseMode` is false, so the release build does not contain it. Cost: `Analyzer` gains a settings parameter whose defaults are today's constants.
2. A separate benchmark app sharing `analyzer.dart`. Keeps the product untouched, but needs its own project, permissions and model loading, and measures a process that is not the product's.
3. `integration_test` driven from the Mac. Automates runs, but adds a test harness in debug-like conditions and still needs approach 1's settings object.

The owner chose that accuracy is judged against the current settings as reference, plus the owner's own marking of the faces the settings disagree on (option B, 12 December 2026).

## Stage A: benchmark harness (no product behaviour change)

**Settings object.** `DetCfg { int px; bool accurate; double minFace; bool quickPass; int par; }` in `analyzer.dart`. `DetCfg.product` holds today's values (2048, accurate, 0.02, quick pass on, 1). `Analyzer.analyze(Shot s, {DetCfg cfg = DetCfg.product})`. A unit test pins `DetCfg.product` to today's constants, so stage A cannot change the product.

**Sample.** 200 photos, chosen once and saved (`bench_sample.json`, asset ids): 8 runs of 25 photos that are consecutive in capture time, the runs spread evenly over the gallery's years, chosen deterministically from the listing. Consecutive photos are needed so that bursts (near-duplicates) are in the sample as they are in real scans. Every benchmark run uses exactly these ids; a missing id fails the run and nothing is silently replaced.

**A run.** One settings object over the whole sample, on fresh `Shot` copies. It never reads or writes `scan_cache.json`, `faces.json` or `scan_job.json`. Screen kept on, app in front. It records per photo: time per part, detection image size, every face (normalised box, width in pixels, smile, eyes, eligible for recognition or not), error text; and for the run: wall time, the process's resident memory sampled after every photo (`ProcessInfo.currentRss`; not `maxRss`, which is a lifetime peak and would carry over from an earlier run), frame timings while the progress screen is shown (worst frame, share of frames over 32 ms), and the embeddings of eligible faces. Results go to `bench/<run>.json` in the app documents directory. Embeddings and anything that identifies a photo stay in a separate on-device file that is never copied off the phone; the file copied to the Mac holds counts and timings only.

**Battery and heat.** Read from the Mac over wireless adb with the phone unplugged (a cable charges the phone and spoils both): `dumpsys battery` (level, charge counter if the phone reports one, temperature) and the thermal status, sampled every 10 s, plus `dumpsys meminfo` for the app. Before each run the script waits until the battery temperature is back within 1 degree C of the first run's start. The reference settings run first and again last; the difference between those two runs is reported as the measurement noise. If the charge counter is not available, battery is reported only for the two full runs of stage C, by level.

**Comparing faces.** Within a photo, two faces from different runs are the same face when their normalised boxes overlap with IoU >= 0.4. Against the reference run each other run has "lost" faces and "added" faces.

**The owner's marking.** A dev-only screen (Hebrew) shows, one by one, each face that at least one run found and at least one run did not, cut from the photo, with three answers: `פנים`, `לא פנים`, `לא בטוח`. Each disputed face is asked once. From the answers, per run: missed faces (marked as faces, not found) and false detections (found, marked as not faces), each also counted for recognition-eligible faces alone. Stated limit: a face every run misses and a false detection every run makes are invisible to this method.

**People.** On the device, each run's embeddings are grouped with the product's clustering at normal sensitivity. Against the reference run, over faces present in both: the share of face pairs whose "same person / different person" answer changed, the number of people shown (3 faces or more), and the cosine similarity between the two runs' vectors of the same face (mean and 10th percentile).

**Entry.** Long press on the version label, only when `kReleaseMode` is false.

## Stage B: experiments and the comparison report

Runs, all on the sample:

| Question | Runs |
|---|---|
| Reference | product settings, first and last |
| Image size | accurate at 1536, 1280, 1024 (2048 is the reference) |
| Detector settings | at the best size: `minFace` 0.04; fast mode |
| Quick pass | reference without the quick pass (what it really saves) |
| Several at once | `par` 2 and 3, at 2048 and at the best size |

"Best size" is the smallest size that passes the opening thresholds below.

**Several at once.** `par` analyses in flight on the UI isolate, one `FaceDetector` instance per slot. Whether the plugin's native side really runs instances side by side is not known; the runs answer it. If time per photo does not drop, the idea is dropped.

**Skipping near-duplicates: computed, not run.** The reference run already holds full results for every photo, so the skip is simulated from it: with the product's duplicate rule (dHash distance <= 5 within 3 hours), only one photo per group gets detection, chosen by sharpness and exposure alone. Reported: photos skipped, time saved, and the cost, namely in how many groups the product today keeps a different photo (it knows smile and eyes), in how many of those the skip rule's photo has worse eyes or smile, and how many people lose faces or drop under 3 faces. If the cost is not negligible, a second rule is computed: skip only groups of 3 or more.

**Opening thresholds** (the designer's proposal; the owner decides on the report): against the reference, missed recognition-eligible faces up by no more than 2 percentage points; false detections up by no more than 1 point; changed person pairs no more than 2%; no thermal status above "light"; peak memory no more than 1.5 times the reference; share of slow frames no worse than the reference.

**Report.** `docs/superpowers/reports/<date>-scan-speed-benchmark.md`, in Hebrew, aggregate numbers only (the repo is public): one table of all runs, the duplicate simulation, the recommended combination with its expected time for 983 photos, what was not measured, and the adaptive findings (stage F). The owner picks the combination. Nothing in the product changes before that.

## Stage C: the chosen combination in the product

- `DetCfg.product` takes the chosen values; duplicate skipping and `par` go into the scan loop of `main.dart` if chosen.
- If the detection image or detector settings change, faces are measured differently: `kFaceModelId` gets a new suffix and `kAnalysisVersion` goes up only if the report shows that mixing old and new records would hurt grouping; otherwise old records stay valid and nothing is analysed again. The report states which.
- A skipped duplicate is recorded as analysed with a "duplicate, faces not measured" mark, so it is never planned again and never shown as a failed detection.
- The checkpoint (`ScanJob`) keeps its meaning with `par` > 1: a photo counts as done only when its own analysis has finished.
- Verification: one full scan with the reference settings and one with the chosen settings over the same planned photos, through the benchmark (no cache), phone unplugged: total time, battery, temperature curve, memory.

## Stage D: durable checkpoint, proven

Already built in 0.12.0: `scan_job.json` saved every 20 s and at pause, hold and cancel; a card offers to continue after a restart; analysed photos are in the cache and are not planned again. Not yet proven, and done here on the phone with the `.dev` app in mid-scan: swipe away; `am force-stop`; process kill; phone reboot (only with the owner's go-ahead at that moment). For each: the card appears, the count is at most 20 s behind, the scan continues, and the number of analyses performed equals the number planned (no photo twice).

Known gaps from the 0.12.0 review, fixed in this stage: failed photos are saved only at the end of a scan; the error path saves the job but not the cache; the faces file is not awaited on pause and hold.

## Stage E: background scan

**Android, step 1: a throwaway spike.** A foreground service with a progress notification that only keeps the app's process alive and prioritised, while the scan keeps running where it runs today (the app's main isolate). Candidate: the `flutter_foreground_task` package pinned to an exact version, with the service and permissions (`FOREGROUND_SERVICE`, its typed variant, `POST_NOTIFICATIONS`) added through `patch.py`. To be read from Android's documentation at plan time, not assumed: which foreground service type fits on-device photo analysis on Android 14 and later, and the daily time limits some types have from Android 15. The spike answers, by measurement: do gallery thumbnails, ML Kit and the face model keep working with the activity stopped and with the screen off; photos per minute against the foreground; battery and temperature over 15 minutes; whether Samsung's battery management stops it.

**Android, step 2: product**, only if the spike works: the service starts with a scan and stops on finish, pause, cancel and error; the notification shows `נותחו N מתוך M` and a pause action; 0.12.0's rule "hold when the app leaves the foreground" applies only when the service could not start (for example the notification permission was refused), and then the screen says that the scan waits for the app to be open. If the activity is destroyed (app swiped away) the scan stops and the checkpoint of stage D takes over. Running the scan in a separate background isolate that survives a swipe was considered and rejected: it means moving the whole scan state and every plugin into a second engine, a rewrite the checkpoint makes unnecessary.

**iOS: proposal only**, written into the report, each point checked against Apple's current documentation before it is stated as fact: keep the screen on while the app is open (as today); a short background task on leaving the app to finish the current photo and save; a system-scheduled processing task for continuing while charging, which iOS does not guarantee; and whether the newer user-started continued-processing task fits. No iOS code.

## Stage F: adaptive processing

Examined with stage B and C data, not assumed needed. Candidates, cheapest first:

1. `par` from the number of processor cores (known to Dart without a plugin).
2. Self-throttling without any native code: when the moving average time per photo rises more than 50% above the scan's first 50 photos (what thermal throttling looks like from inside), `par` drops by one; it never rises again in that scan.
3. Reading the phone's thermal status and memory pressure directly, which needs native code through `patch.py` or a package.

The report says which of these the data supports. Candidate 3 is built only if the full runs of stage C reach a thermal status above "light" or memory grows during the run.

## Clarifications after the builder check (designer's calls unless marked)

1. **Who does what on the phone.** The owner taps (long press, marking faces, opening the app) and decides on a reboot; the agent builds, installs and reads the phone over adb. Wireless adb is already paired (seen 12 December 2026). The phone reports Android 17, so the foreground-service time limits introduced in Android 15 apply. The 0.12.0 code is on branch `scan-control`; its final whole-branch review is still owed and comes before `scan-speed` is cut.
2. **Quick pass in the runs.** On in every run except the "Quick pass" row, because the question is the product's time. That row is run twice: at 2048 and at the best size. The report says that "best size" is therefore conditional on the 100 px quick-pass rule, which is not varied.
3. **Memory.** From samples, per run: `currentRss` after every photo and `dumpsys meminfo` every 10 s; the report gives each run's highest sample. All runs can share one process.
4. **Duplicate skipping in the scan loop (stage C, if chosen).** `analyze` is split into a pixel step (thumbnail, statistics, hash) and a detection step. A scan processes each year's planned photos in capture order; the pixel step runs ahead until the current group of near-duplicates ends (the next photo is not a duplicate of the group), then detection runs on the group's best photo by sharpness and exposure. Groups are formed among the photos of this scan only; a photo that duplicates an already cached one is not skipped. Skipped photos have no faces, so they add nothing to a person's face count or photo count. The simulation in stage B uses exactly this rule.
5. **From the sample to a real scan.** Accepted with a caveat in the report: the sample is not weighted to the planner's output; the two full runs of stage C are the real measurement.
6. **No smaller size passes.** Then the best size is 2048 and the later runs use it.
7. **Marking volume.** At most 300 disputed faces are asked, recognition-eligible ones first, then by size; the screen can be left and resumed and the last answer undone. If more remain, the report says how many were not marked and counts them separately.

## Versions and branches

Branch `scan-speed`, cut from `scan-control` after 0.12.0's final review. Stage A and B change no product behaviour and need no version bump. Stage C and D ship as 0.12.1+20; stage E as 0.13.0+21. Albums become 0.14.0.

## Calls made by the designer (not decided by the owner)

1. Sample of 200 photos in 8 consecutive runs of 25.
2. Face matching at IoU 0.4.
3. The list of runs in stage B, and simulating duplicate skipping instead of running it.
4. The opening thresholds.
5. Battery and heat read over wireless adb, with a cool-down between runs.
6. Benchmark entry by long press on the version label, dev builds only.
7. Background scan in the main isolate behind a foreground service, not a second isolate.
8. Version numbers and the branch name.
9. The report is in Hebrew and committed to the public repo with aggregate numbers only.

## Left to the builder

File layout of the benchmark code, JSON field names, the look of the dev-only screens, the sampling script, and test structure.
