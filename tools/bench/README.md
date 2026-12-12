# Scan-speed benchmark: Mac side

Two scripts around the dev app's benchmark (`app/lib/bench.dart`). Python 3 standard library and bash only (macOS or Linux).
Nothing here is device-tested: the scripts were checked only against fictional text and a fictional `export.json`.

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
| Missed eligible faces up by at most 2 points | `cmp.missedEl / marks.realEl` of the run minus the same ratio of `ref-a`, in percentage points. Denominator `marks.realEl`: all real recognition-eligible faces = faces every run found (assumed real) plus disputed faces the owner marked as faces. The report also shows `cmp.missed / marks.real` (not limited to eligible faces). `לא נמדד` when `realEl` is 0 or absent |
| False detections up by at most 1 point | `cmp.falseEl / cmp.foundEl` minus the same for `ref-a`. Denominator: recognition-eligible faces the run found. Only disputed faces were asked, so the numerator is a lower bound. `לא נמדד` when `foundEl` is 0 |
| Changed person pairs at most 2% | `cmp.pairChange` (share of face pairs whose same-person answer changed, over faces matched to the reference, eligible in both and with a vector in both; the denominator `cmp.pairN` is shown next to it), absolute, not relative to the reference. `לא נמדד` when `pairChange` is null (no private file, no model, or under 2 pairs) |
| No thermal status above "light" | highest `thermal_status` among the samples between the run's `start` and `end`, at most 1. `לא נמדד` when no sample has it |
| Peak memory at most 1.5x the reference | `rssMax` of the run / `rssMax` of `ref-a` (RSS from the app's export; the PSS column from adb is shown but not used) |
| Slow frames no worse than the reference | `frames.over32 / frames.n` of the run at most that of `ref-a` (frames over 32 ms). Strict: no tolerance |

Limits, also in the report footnotes: faces every run found are assumed real, so a false detection all runs make and a face all runs miss are invisible.
`marks.unmarked` above 0 (disputed faces the owner did not answer) makes the missed and false figures lower bounds; the report's "סימון" section shows
`asked`, `unmarked` and `orphanMarks`. A run with `noVec` above 0 (photos with eligible faces but no face vectors) gets a warning: its people figures are partial.
People shown, changed pairs and similarity are null in the export when the run lacks its private file or the face model, and print `לא נמדד`;
a threshold that needs one is `לא הוכרע (חסר מדד)`.

A run whose start temperature (last sample up to 30 s before `start`, else the first one in the run) is more than 1.0 C above `T0` (first reading in
the CSV) is marked `לחזור על ההרצה`. The verdict is `עובר` (all measured and passed), `לא עובר` (any failed) or `לא הוכרע (חסר מדד)`.

## Tests

`python3 -m unittest discover -s tools/bench -p 'test_*.py'` and `bash -n tools/bench/sample.sh`. All fixtures are fictional.

## After a crash: the hold file

If `sample.sh` is killed, or adb is unreachable when it exits, `bench/hold` may stay on the phone and the app keeps waiting. `sample.sh` removes it
at start (before the first reading) and on exit, and prints a warning on stderr with the exact command when a removal fails. By hand:

    adb shell rm -f /sdcard/Android/data/app.smileyon.smileyon_app.dev/files/bench/hold

The stop button in the app (`עצרו`) also ends the wait.

## Sessions and T0

`sample.sh` refuses to write to an existing CSV unless `--append` is given. One benchmark phase should be one sampling session: `report.py` takes T0 as
the first temperature in the CSV, so an appended file would have a T0 different from the one `sample.sh` used for the hold decisions.
A reading where adb returned nothing is still written (timestamp only) and a line with `קריאה נכשלה` and the time goes to stderr; if the phone becomes
plugged in a warning goes to stderr and the reading is written as usual (the report prints `לא נמדד` for a battery that rose, with a footnote).
The report is in Hebrew; only run names, numbers and the units mAh, MB, ms and °C stay in Latin letters.
