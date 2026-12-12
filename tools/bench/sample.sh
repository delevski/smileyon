#!/bin/bash
# Usage: sample.sh <out.csv>
# Every SAMPLE_INTERVAL seconds (default 10) appends  epoch_ms,level,charge_uah,batt_temp_c,thermal_status,pss_kb  from adb.
# An empty field means the phone did not report that value. Refuses to start while the phone is plugged in.
# While the battery is warmer than the first reading + 1.0 C it keeps the file bench/hold in the app's external files directory
# (the app waits while it exists); it removes the file otherwise and on exit. Stop with Ctrl-C.
# The only adb commands that change anything are the creation and removal of that hold file.
set -u
OUT="${1:-}"
[ -n "$OUT" ] || { echo "usage: $0 <out.csv>" >&2; exit 2; }
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=parse.sh
. "$HERE/parse.sh"
PKG=app.smileyon.smileyon_app.dev
DIR=/sdcard/Android/data/$PKG/files
INTERVAL="${SAMPLE_INTERVAL:-10}"

bat="$(adb shell dumpsys battery 2>/dev/null | tr -d '\r')"
[ "$(printf '%s\n' "$bat" | parse_has_battery)" = yes ] || { echo "no battery data from adb: is the phone connected and authorised?" >&2; exit 1; }
if [ "$(printf '%s\n' "$bat" | parse_plugged)" = yes ]; then
  echo "the phone is plugged in (a cable charges it and spoils the battery figures): unplug it, use wireless adb" >&2
  exit 1
fi

[ -f "$OUT" ] || echo "epoch_ms,level,charge_uah,batt_temp_c,thermal_status,pss_kb" > "$OUT"
now_ms() { python3 -c 'import time; print(int(time.time()*1000))'; }
holding=no
release() { adb shell "rm -f $DIR/bench/hold" >/dev/null 2>&1; }
trap 'release; exit 0' INT TERM
trap 'release' EXIT
T0=""
while :; do
  ts="$(now_ms)"
  bat="$(adb shell dumpsys battery 2>/dev/null | tr -d '\r')"
  level="$(printf '%s\n' "$bat" | parse_level)"
  charge="$(printf '%s\n' "$bat" | parse_charge)"
  temp="$(printf '%s\n' "$bat" | parse_temp)"
  therm="$(adb shell dumpsys thermalservice 2>/dev/null | parse_thermal)"
  pss="$(adb shell dumpsys meminfo "$PKG" 2>/dev/null | parse_pss)"
  echo "$ts,$level,$charge,$temp,$therm,$pss" >> "$OUT"
  [ -n "$T0" ] || T0="$temp"
  if [ -n "$temp" ] && [ -n "$T0" ]; then
    if temp_above "$temp" "$T0" && adb shell "[ -d $DIR ]" >/dev/null 2>&1; then
      if adb shell "mkdir -p $DIR/bench && touch $DIR/bench/hold" >/dev/null 2>&1; then holding=yes; fi
    else
      if [ "$holding" = yes ] || adb shell "[ -f $DIR/bench/hold ]" >/dev/null 2>&1; then
        release && holding=no
      fi
    fi
  fi
  sleep "$INTERVAL"
done
