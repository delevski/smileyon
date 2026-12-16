#!/bin/bash
# Usage: sample.sh [--append] <out.csv>
# Every SAMPLE_INTERVAL seconds (default 10) appends  epoch_ms,level,charge_uah,batt_temp_c,thermal_status,pss_kb  from adb.
# An empty field means the phone did not report that value. Refuses to start while the phone is plugged in, and refuses to append to an
# existing file unless --append is given (one benchmark phase = one sampling session, so that T0 is the same in this script and in report.py).
# While the battery is warmer than the first reading + 1.0 C it keeps the file bench/hold in the app's external files directory
# (the app waits while it exists), for at most 15 minutes per continuous wait (then it releases the file until the temperature has dropped
# below that limit once); it removes the file at start, when the battery cools and on exit. Every adb call is cut after ADB_TIMEOUT seconds
# (default 8). On every sample one status line (time, temperature, T0, hold) goes to stderr. Stop with Ctrl-C.
# The only adb commands that change anything are the creation and removal of that hold file.
set -u
APPEND=no
if [ "${1:-}" = "--append" ]; then APPEND=yes; shift; fi
OUT="${1:-}"
[ -n "$OUT" ] || { echo "usage: $0 [--append] <out.csv>" >&2; exit 2; }
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=parse.sh
. "$HERE/parse.sh"
PKG=app.smileyon.smileyon_app.dev
DIR=/sdcard/Android/data/$PKG/files
INTERVAL="${SAMPLE_INTERVAL:-10}"
ADB_T="${ADB_TIMEOUT:-8}"
if [ -e "$OUT" ] && [ "$APPEND" != yes ]; then
  echo "$OUT already exists: pass --append to add to it (T0 would then differ from report.py's), or choose another file" >&2
  exit 2
fi

RM_CMD="adb shell rm -f $DIR/bench/hold"
released=""
release() {
  if bounded "$ADB_T" adb shell "rm -f $DIR/bench/hold" >/dev/null 2>&1; then return 0; fi
  echo "warning: could not remove the hold file; the app keeps waiting until it is removed. Run by hand: $RM_CMD (or press the stop button in the app)" >&2
  return 1
}

bat="$(bounded "$ADB_T" adb shell dumpsys battery 2>/dev/null | tr -d '\r')"
[ "$(printf '%s\n' "$bat" | parse_has_battery)" = yes ] || { echo "no battery data from adb: is the phone connected and authorised?" >&2; exit 1; }
if [ "$(printf '%s\n' "$bat" | parse_plugged)" = yes ]; then
  echo "the phone is plugged in (a cable charges it and spoils the battery figures): unplug it, use wireless adb" >&2
  exit 1
fi
release   # a hold file left by an earlier session must not stop the app
[ -f "$OUT" ] || echo "epoch_ms,level,charge_uah,batt_temp_c,thermal_status,pss_kb" > "$OUT"
now_ms() { python3 -c 'import time; print(int(time.time()*1000))'; }
holding=no
hstate=off
hsince=""
plug_prev=""
final_release() { [ "$(release_once "$released")" = yes ] || return 0; released=done; release; }
trap 'final_release; exit 0' INT TERM
trap 'final_release' EXIT
T0=""
while :; do
  ts="$(now_ms)"
  bat="$(bounded "$ADB_T" adb shell dumpsys battery 2>/dev/null | tr -d '\r')"
  level="$(printf '%s\n' "$bat" | parse_level)"
  charge="$(printf '%s\n' "$bat" | parse_charge)"
  temp="$(printf '%s\n' "$bat" | parse_temp)"
  therm="$(bounded "$ADB_T" adb shell dumpsys thermalservice 2>/dev/null | parse_thermal)"
  pss="$(bounded "$ADB_T" adb shell dumpsys meminfo "$PKG" 2>/dev/null | parse_pss)"
  csv_line "$ts" "$level" "$charge" "$temp" "$therm" "$pss" >> "$OUT"
  if reading_failed "$level"; then echo "קריאה נכשלה ($(date +%H:%M:%S)): adb לא החזיר נתוני סוללה" >&2; fi
  plug_now="$(printf '%s\n' "$bat" | parse_plugged)"
  case "$(plug_event "$plug_prev" "$plug_now")" in
    plugged) echo "warning: the phone is plugged in now ($(date +%H:%M:%S)); battery figures are spoiled" >&2 ;;
    unplugged) echo "the phone is unplugged again ($(date +%H:%M:%S))" >&2 ;;
  esac
  plug_prev="$plug_now"
  [ -n "$T0" ] || T0="$temp"
  prev_state="$hstate"
  # shellcheck disable=SC2046
  set -- $(hold_step "$temp" "$T0" "$hstate" "$hsince" "$((ts / 1000))")
  hstate="$1"; hsince="${2:-}"
  if [ "$hstate" = capped ] && [ "$prev_state" != capped ]; then
    echo "ההשהיה בוטלה אחרי 15 דקות של המתנה רצופה ($(date +%H:%M:%S)); היא תחזור רק אחרי שהטמפרטורה תרד מתחת לסף פעם אחת" >&2
  fi
  # a missing temperature means no hold (hold_step), so a failed reading releases the file rather than keep the app waiting
  if [ "$(hold_on "$hstate")" = yes ]; then
    if bounded "$ADB_T" adb shell "[ -d $DIR ]" >/dev/null 2>&1 && bounded "$ADB_T" adb shell "mkdir -p $DIR/bench && touch $DIR/bench/hold" >/dev/null 2>&1; then holding=yes; fi
  elif [ "$holding" = yes ] || bounded "$ADB_T" adb shell "[ -f $DIR/bench/hold ]" >/dev/null 2>&1; then
    release && holding=no
  fi
  shown="$hstate"; if [ "$shown" = on ] && [ "$holding" != yes ]; then shown=off; fi   # "on" only while the file is really there
  status_line "$(date +%H:%M:%S)" "$temp" "$T0" "$shown" >&2
  sleep "$INTERVAL"
done
