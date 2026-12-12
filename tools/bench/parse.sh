#!/bin/bash
# Parsing of adb "dumpsys" text, kept apart from sample.sh so that tests can run it on fictional text.
# Every function reads the dumpsys output on stdin and prints one value, or nothing when the value is not reported.
# The exact dumpsys formats on the target phone (Samsung, Android 17) are NOT verified until the first run.

# dumpsys battery: "  level: 87"
parse_level() { tr -d '\r' | awk '/^[ \t]*level:[ \t]*[0-9]+/ { sub(/^[ \t]*level:[ \t]*/, ""); print $1+0; exit }'; }

# dumpsys battery: "  Charge counter: 3012345" (microampere-hours); absent on some phones
parse_charge() { tr -d '\r' | awk 'tolower($0) ~ /^[ \t]*charge counter:[ \t]*-?[0-9]+/ { sub(/^[^:]*:[ \t]*/, ""); print $1+0; exit }'; }

# dumpsys battery: "  temperature: 312" (tenths of a degree C) -> "31.2"
parse_temp() { tr -d '\r' | awk '/^[ \t]*temperature:[ \t]*-?[0-9]+/ { sub(/^[ \t]*temperature:[ \t]*/, ""); printf "%.1f\n", ($1+0)/10; exit }'; }

# dumpsys battery: prints "yes" when any power source line says true
parse_plugged() { tr -d '\r' | awk 'tolower($0) ~ /^[ \t]*(ac|usb|wireless|dock) powered:[ \t]*true/ { print "yes"; exit }'; }

# dumpsys battery: prints "yes" when the output looks like a battery dump at all
parse_has_battery() { tr -d '\r' | awk '/^[ \t]*level:[ \t]*[0-9]+/ { print "yes"; exit }'; }

# dumpsys thermalservice: "Thermal Status: 1" (0 none ... 6 shutdown); also accepts "Current thermal status: 1" and "mStatus: 1"
parse_thermal() {
  tr -d '\r' | awk 'tolower($0) ~ /^[ \t]*(thermal status|current thermal status|mstatus|current status)[ \t]*[:=][ \t]*[0-6][ \t]*$/ { sub(/^[^:=]*[:=][ \t]*/, ""); print $1+0; exit }'
}

# dumpsys meminfo <package>: "TOTAL PSS:   123456   TOTAL RSS: ..." (newer) or a table row "TOTAL   123456 ..." (older); KB
parse_pss() {
  tr -d '\r' | awk '
    /TOTAL PSS:[ \t]*[0-9]+/ { s = $0; sub(/.*TOTAL PSS:[ \t]*/, "", s); split(s, a, /[ \t]+/); print a[1]+0; done = 1; exit }
    !t && /^[ \t]*TOTAL[ \t]+[0-9]+/ { s = $0; sub(/^[ \t]*TOTAL[ \t]+/, "", s); split(s, a, /[ \t]+/); t = a[1]+0 }
    END { if (!done && t != "") print t }'
}

# parse_hot <temp> <t0>: succeeds when temp is above t0 + 1.0
temp_above() { awk -v t="$1" -v t0="$2" 'BEGIN { exit !(t != "" && t0 != "" && t + 0 > t0 + 1.0) }'; }

# hold_wanted <temp> <t0>: prints "yes" when the hold file should exist (temperature known and above t0 + 1.0), else "no". A missing temperature means "no".
hold_wanted() { if temp_above "$1" "$2"; then echo yes; else echo no; fi; }

# hold_step <temp> <t0> <state> <since_s> <now_s> [cap_s]: the hold decision for one sample. Prints "<state> <since_s>".
# States: off (no hold), on (hold since <since_s>), capped (a continuous hold reached cap_s, default 900 s = 15 minutes: released until the
# temperature has dropped to t0 + 1.0 or below once). A missing temperature means no hold, but does not end a capped state (it is not a drop).
hold_step() {
  local t="${1:-}" t0="${2:-}" st="${3:-off}" since="${4:-}" now="$5" cap="${6:-900}"
  if [ -z "$t" ] || [ -z "$t0" ]; then
    if [ "$st" = capped ]; then echo "capped $since"; else echo "off $now"; fi
    return 0
  fi
  if temp_above "$t" "$t0"; then
    case "$st" in
      on) if [ $((now - since)) -ge "$cap" ]; then echo "capped $since"; else echo "on $since"; fi ;;
      capped) echo "capped $since" ;;
      *) echo "on $now" ;;
    esac
  else
    echo "off $now"
  fi
}

# hold_on <state>: prints "yes" when the hold file should exist in that state (only "on"), else "no"
hold_on() { if [ "${1:-}" = on ]; then echo yes; else echo no; fi; }

# status_line <time> <temp> <t0> <state>: the one status line sample.sh prints to stderr on every sample (Hebrew; T0 and °C stay in Latin)
status_line() {
  local t="${2:-}" t0="${3:-}" h
  case "${4:-}" in on) h='פעילה' ;; capped) h='בוטלה אחרי 15 דקות, עד שהטמפרטורה תרד' ;; *) h='כבויה' ;; esac
  printf '%s · טמפ׳ %s · T0 %s · השהיה: %s\n' "$1" "${t:+$t °C}${t:-לא נמדד}" "${t0:+$t0 °C}${t0:-לא נמדד}" "$h"
}

# csv_line <epoch_ms> <level> <charge> <temp> <thermal> <pss>: one CSV line; every value may be empty
csv_line() { printf '%s,%s,%s,%s,%s,%s\n' "$1" "${2:-}" "${3:-}" "${4:-}" "${5:-}" "${6:-}"; }

# failed_reading: succeeds when the battery text has no level (adb returned nothing usable)
reading_failed() { [ -z "$1" ]; }

# release_once <flag>: prints "yes" the first time (flag empty), "no" afterwards (flag "done"), so the hold file is released at most once on exit
release_once() { if [ "${1:-}" = done ]; then echo no; else echo yes; fi; }

# plug_event <previous plugged yes|""> <now plugged yes|"">: prints "plugged" or "unplugged" when the state changed, else nothing
plug_event() {
  local a="${1:-}" b="${2:-}"
  if [ "$a" != yes ] && [ "$b" = yes ]; then echo plugged; elif [ "$a" = yes ] && [ "$b" != yes ]; then echo unplugged; fi
}

# bounded <seconds> <command...>: runs the command, killed after the time (stock macOS has no timeout command); status 142 or non-zero when it was cut
bounded() { local n="$1"; shift; perl -e 'alarm shift; exec @ARGV or exit 127' "$n" "$@"; }
