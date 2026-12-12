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

# csv_line <epoch_ms> <level> <charge> <temp> <thermal> <pss>: one CSV line; every value may be empty
csv_line() { printf '%s,%s,%s,%s,%s,%s\n' "$1" "${2:-}" "${3:-}" "${4:-}" "${5:-}" "${6:-}"; }

# failed_reading: succeeds when the battery text has no level (adb returned nothing usable)
reading_failed() { [ -z "$1" ]; }
