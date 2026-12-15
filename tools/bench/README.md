# Scan-speed benchmark: Mac side

Two scripts around the dev app's benchmark (`app/lib/bench.dart`). Python 3 standard library and bash only (macOS or Linux).
Nothing here is device-tested: the scripts were checked only against fictional text and a fictional `export.json`.

## Procedure (one sampling session per phase)

1. On the phone: Do Not Disturb on; the phone unplugged (wireless adb) and charged above 80%.
2. Open the benchmark screen in the dev app (long press on the version label) and leave it open for about 10 minutes.
3. Then start `tools/bench/sample.sh phase1.csv` on the Mac, so that T0 (its first temperature) is the temperature of a phone with its screen on.
4. Tap `הריצו את שלב 1` and leave the phone alone until the phase ends; stop `sample.sh` with Ctrl-C.
5. Phase 2 the same way, with its own file (`phase2.csv`).
6. Phase 3 (verification, `הריצו את שלב 3 (אימות)`): `noquick-p2`, `p2-c`, `noquick-c`, `ref-d`, preceded by `ref-a` when the current sample has no complete `ref-a`. It needs neither phase 1 nor a best size. Its own CSV (`phase3.csv`).
7. One report at the end with both files: `python3 tools/bench/report.py export.json report.md phase1.csv phase2.csv`.

### Large-sample session

`מדגם חדש: תמונות גדולות` (`Bench.newSample`) builds a new 200-photo sample from gallery photos whose original short side is at least 2000 px, and moves every
file of the current sample (sample, best size, marks, run and private files) into `bench/old-<hash of the old sample>/` on the phone (`-2`, `-3` when it exists); nothing is deleted, and `export.json` is not touched.
With fewer than 200 large photos nothing changes. Order of a large-sample session: new sample -> phase 3 (`ref-a` first, since the new sample has none) -> mark faces -> export -> report with that session's CSV only
(`report.py export.json report.md phase3.csv`). The noise table then also lists `ref-d`. Not run on a device.

The CSV files, `export*.json` and `report*.md` in this directory are ignored by git (`.gitignore`); a report that should be kept goes under `docs/`.

## sample.sh

`tools/bench/sample.sh [--append] <out.csv>` reads the phone over adb every 10 s (`SAMPLE_INTERVAL` changes it) and appends
`epoch_ms,level,charge_uah,batt_temp_c,thermal_status,pss_kb`:

- `dumpsys battery`: `level`, `Charge counter` (microampere-hours), `temperature` / 10.
- `dumpsys thermalservice`: the current thermal status number (0 none, 1 light, 2 moderate, 3 severe, 4 critical, 5 emergency, 6 shutdown).
- `dumpsys meminfo app.smileyon.smileyon_app.dev`: TOTAL PSS in KB.

An empty field means the phone did not report the value. The script refuses to start when `dumpsys battery` shows AC, USB, wireless or dock power
(a cable charges the phone and spoils the battery figures: use wireless adb). The first temperature reading is `T0`. While the battery is more
than 1.0 C above `T0`, and the app's external files directory exists, it creates `bench/hold` there
(`/sdcard/Android/data/app.smileyon.smileyon_app.dev/files/bench/hold`); the app waits while the file exists. It removes the file when the
battery is back within 1.0 C and on exit. A continuous hold lasts at most 15 minutes: then the file is removed and not created again until the
temperature has dropped to T0 + 1.0 C or below once (the report's hot-start flag covers a run that starts warm that way). These two are the only
adb commands that change anything. Every adb call is cut after 8 s (`ADB_TIMEOUT` changes it), so a hanging adb costs one empty field, not the
session. On every sample one status line goes to stderr: the time, the temperature, T0 and whether the hold is on (`פעילה`, `כבויה`, or
`בוטלה אחרי 15 דקות`). Stop with Ctrl-C.

The parsing and the hold decision (`hold_step`, `hold_on`, `status_line`) are in `parse.sh` (small functions, the parsers read dumpsys text on stdin) and are tested by `test_parse.py` on fictional dumpsys text, including a
missing charge counter, a missing thermal status and a missing process.

**The exact `dumpsys` formats on the target phone (Samsung, Android 17) are unverified until the first run.** If a column comes out empty in the
first CSV, look at the raw `adb shell dumpsys ...` text and fix the matching function in `parse.sh`.

## report.py

`python3 tools/bench/report.py <export.json> <out.md> <samples.csv> [<samples2.csv> ...]` writes the Hebrew report (tables of times, faces against
the reference, people, device, measurement noise `ref-a` against `ref-b` / `ref-c`, the duplicate simulation, and each run against the opening
thresholds). Several sample files are allowed (one per sampling session): T0 is taken per file, and a run is joined to the file whose time span
(first to last sample) contains its start; a run that starts in no file's span gets `לא נמדד` for every device figure.
It refuses (non-zero exit, usage on stderr, nothing written) when the export does not end in `.json`, the output does not end in `.md`, a
samples file does not end in `.csv`, the output is one of the inputs, an input cannot be read, or a samples file has no data rows (the message
names it). All inputs are read before the output is opened, so the old argument order can never overwrite a samples file.
A figure missing in the export (null), the CSV (empty) or the run's time window prints `לא נמדד`, never 0. The report holds aggregate numbers
only: the export carries no photo id, and nothing is added.

Seconds per photo = the run's wall time / photos, always (also with 2 or 3 analyses at once, where per-photo times overlap). The expected time for
983 photos = seconds per photo x 983, an extrapolation from the 200-photo sample. Beside it: the run's seconds per photo as a ratio to `ref-a` and
to `ref-b` (when present), and the mean large-image time per photo (`timing.bigImg / timing.n`, quick-pass photos count as 0). The first run that
asks for a size may pay for decoding that later runs get from the gallery's cache, and peak memory depends on what earlier runs left behind, so
both depend on the run order (footnoted in the report).

### Threshold definitions (what the export provides)

Reference = `ref-a`. Opening thresholds from the spec (the owner decides):

| Threshold | Definition used |
|---|---|
| Faces lost for recognition at most 2% | `cmp.elLost / cmp.refEl` of the run (0 for `ref-a` by definition, so the limit is absolute). `refEl`: real faces (undisputed, or disputed and marked 'f') that are eligible in `ref-a`, over the photos where the run has no error (per run). `elLost`: those the run did not find, or found but not as eligible (a smaller detection image can make an eligible face too small). Best case as stated; worst case `(elLost + unkElLost) / refEl`. Both pass: `עובר`; both fail: `לא עובר`; they differ: `לא הוכרע (נדרש סימון נוסף)`. Beside it, not in the threshold: `cmp.missedEl / marks.realEl` and `cmp.missed / marks.real` as before. `לא נמדד` when `refEl` is 0 or absent |
| False detections up by at most 1 point | `cmp.falseEl / cmp.foundEl` minus the same for `ref-a` (best case); worst case `(falseEl + unkFoundEl) / foundEl` minus the same for `ref-a` (whose `unkFoundEl` is 0). Same three outcomes. Faces every run finds were never asked, so even the worst case can miss a false detection all runs make. `לא נמדד` when `foundEl` is 0 |
| Changed person pairs at most 2% | `cmp.pairChange` (share of face pairs whose same-person answer changed, over faces matched to the reference, eligible in both and with a vector in both; the denominator `cmp.pairN` is shown next to it), absolute, not relative to the reference. `לא נמדד` when `pairChange` is null (no private file, no model, or under 2 pairs) |
| No thermal status above "light" | highest `thermal_status` among the samples between the run's `start` and `end`, at most 1. `לא נמדד` when no sample has it |
| Peak memory at most 1.5x the reference | `rssMax` of the run / `rssMax` of `ref-a` (RSS from the app's export; the PSS column from adb is shown but not used) |
| Slow frames no worse than the reference | `frames.over32 / frames.n` of the run at most that of `ref-a` (frames over 32 ms). Strict: no tolerance |

Unanswered disputed faces (over the cap of 300 answers, or answered 'u') are unknown. Per run the export counts them against `ref-a`:
`unkLost` (found by `ref-a`, not by the run), `unkElLost` (eligible in `ref-a`, not found by the run as eligible), `unkFound` and `unkFoundEl`
(found by the run, eligible by its own flag for the latter, not by `ref-a`: possible false detections). The best case counts them as found
correctly, the worst case adds them to the lost / false counts.

Limits, also in the report footnotes: faces every run found are assumed real, so a false detection all runs make and a face all runs miss are invisible.
The report's "סימון" section shows `asked`, `unmarked` and `orphanMarks`. A run with `noVec` above 0 (photos with eligible faces but no face vectors) gets a warning: its people figures are partial.
People shown, changed pairs and similarity are null in the export when the run lacks its private file or the face model, and print `לא נמדד`;
a threshold that needs one is `לא הוכרע (חסר מדד)`.

A run whose start temperature (last sample up to 30 s before `start`, else the first one in the run) is more than 1.0 C above `T0` (first reading in
its sample file) is marked `לחזור על ההרצה`. A run with more photo errors than `ref-a` gets the verdict `לא הוכרע (שגיאות בהרצה)` and a warning
line with its error count: a failed photo returns at once, so its time is too short and must not be read as faster. Otherwise the verdict is
`עובר` (all measured and passed in both cases), `לא עובר` (any failed), `לא הוכרע (חסר מדד)` (a figure missing) or
`לא הוכרע (נדרש סימון נוסף)` (best and worst case differ).

### Export keys per run in `cmp`

`refEl`, `elLost`, `unkLost`, `unkElLost`, `unkFound`, `unkFoundEl` (above), and as before `found`, `foundEl`, `lost`, `lostEl`, `added`,
`addedEl`, `missed`, `missedEl`, `falseN`, `falseEl`, `markedF`, `markedFEl`, `markedN`, `unmarked`, `pairN`, `pairChange`, `simN`, `simMean`,
`simP10`. Runs whose file belongs to another sample (hash `sh` in the run file differs, or is missing) are not in the export at all.

## Tests

`python3 -m unittest discover -s tools/bench -p 'test_*.py'` and `bash -n tools/bench/sample.sh`. All fixtures are fictional.

## After a crash: the hold file

If `sample.sh` is killed, or adb is unreachable when it exits, `bench/hold` may stay on the phone and the app keeps waiting. `sample.sh` removes it
at start (before the first reading) and on exit, and prints a warning on stderr with the exact command when a removal fails. By hand:

    adb shell rm -f /sdcard/Android/data/app.smileyon.smileyon_app.dev/files/bench/hold

The stop button in the app (`עצרו`) also ends the wait.

## Sessions and T0

`sample.sh` refuses to write to an existing CSV unless `--append` is given. One benchmark phase should be one sampling session in its own file:
`report.py` takes T0 as the first temperature of each file, so an appended file would have a T0 different from the one `sample.sh` used for the hold
decisions. Give `report.py` all the files of the benchmark at once.
A reading where adb returned nothing is still written (timestamp only) and a line with `קריאה נכשלה` and the time goes to stderr; if the phone becomes
plugged in a warning goes to stderr and the reading is written as usual (the report prints `לא נמדד` for a battery that rose, with a footnote).
The report is in Hebrew; only run names, numbers and the units mAh, MB, ms and °C stay in Latin letters.
