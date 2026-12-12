# Scan-speed benchmark: Mac side

Two scripts around the dev app's benchmark (`app/lib/bench.dart`). Python 3 standard library and bash only (macOS or Linux).
Nothing here is device-tested: the scripts were checked only against fictional text and a fictional `export.json`.

## sample.sh

`tools/bench/sample.sh <out.csv>` reads the phone over adb every 10 s (`SAMPLE_INTERVAL` changes it) and appends
`epoch_ms,level,charge_uah,batt_temp_c,thermal_status,pss_kb`:

- `dumpsys battery`: `level`, `Charge counter` (microampere-hours), `temperature` / 10.
- `dumpsys thermalservice`: the current thermal status number (0 none, 1 light, 2 moderate, 3 severe, 4 critical, 5 emergency, 6 shutdown).
- `dumpsys meminfo app.smileyon.smileyon_app.dev`: TOTAL PSS in KB.

An empty field means the phone did not report the value. The script refuses to start when `dumpsys battery` shows AC, USB, wireless or dock power
(a cable charges the phone and spoils the battery figures: use wireless adb). The first temperature reading is `T0`. While the battery is more
than 1.0 C above `T0`, and the app's external files directory exists, it creates `bench/hold` there
(`/sdcard/Android/data/app.smileyon.smileyon_app.dev/files/bench/hold`); the app waits while the file exists. It removes the file when the
battery is back within 1.0 C and on exit. These two are the only adb commands that change anything. Stop with Ctrl-C.

The parsing is in `parse.sh` (small functions that read dumpsys text on stdin) and is tested by `test_parse.py` on fictional dumpsys text, including a
missing charge counter, a missing thermal status and a missing process.

**The exact `dumpsys` formats on the target phone (Samsung, Android 17) are unverified until the first run.** If a column comes out empty in the
first CSV, look at the raw `adb shell dumpsys ...` text and fix the matching function in `parse.sh`.

## report.py

`python3 tools/bench/report.py <export.json> <samples.csv> <out.md>` writes the Hebrew report (tables of times, faces against the reference,
people, device, measurement noise `ref-a` against `ref-b` / `ref-c`, the duplicate simulation, and each run against the opening thresholds).
A figure missing in the export (null), the CSV (empty) or the run's time window prints `לא נמדד`, never 0. The report holds aggregate numbers
only: the export carries no photo id, and nothing is added.

Seconds per photo = the run's wall time / photos, always (also with 2 or 3 analyses at once, where per-photo times overlap). The expected time for
983 photos = seconds per photo x 983, an extrapolation from the 200-photo sample.

### Threshold definitions (what the export provides)

Reference = `ref-a`. Opening thresholds from the spec (the owner decides):

| Threshold | Definition used |
|---|---|
| Missed eligible faces up by at most 2 points | `cmp.missedEl / cmp.markedFEl` of the run minus the same ratio of `ref-a`, in points. Denominator: faces the owner marked "face" that are recognition-eligible in at least one run. Only faces disputed between runs were asked, so it is a share of the marked ones. `לא נמדד` when `markedFEl` is 0 |
| False detections up by at most 1 point | `cmp.falseEl / cmp.foundEl` minus the same for `ref-a`. Denominator: recognition-eligible faces the run found. Only disputed faces were asked, so the numerator is a lower bound. `לא נמדד` when `foundEl` is 0 |
| Changed person pairs at most 2% | `cmp.pairChange` (share of face pairs whose same-person answer changed, over faces matched to the reference and eligible in both), absolute, not relative to the reference. `לא נמדד` when `pairN` is 0 |
| No thermal status above "light" | highest `thermal_status` among the samples between the run's `start` and `end`, at most 1. `לא נמדד` when no sample has it |
| Peak memory at most 1.5x the reference | `rssMax` of the run / `rssMax` of `ref-a` (RSS from the app's export; the PSS column from adb is shown but not used) |
| Slow frames no worse than the reference | `frames.over32 / frames.n` of the run at most that of `ref-a` (frames over 32 ms). Strict: no tolerance |

A run whose start temperature (last sample up to 30 s before `start`, else the first one in the run) is more than 1.0 C above `T0` (first reading in
the CSV) is marked `לחזור על ההרצה`. The verdict is `עובר` (all measured and passed), `לא עובר` (any failed) or `לא הוכרע (חסר מדד)`.

## Tests

`python3 -m unittest discover -s tools/bench -p 'test_*.py'` and `bash -n tools/bench/sample.sh`. All fixtures are fictional.
