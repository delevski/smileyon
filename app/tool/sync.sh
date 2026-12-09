#!/bin/bash
# Copies the app sources into the local scratch Flutter project (the repo has no android/ios scaffolding).
set -e
SRC="$(cd "$(dirname "$0")/.." && pwd)"; W="${SCRATCH:-$HOME/development/smileyon_app}"
rm -rf "$W/lib" "$W/test" "$W/assets" && cp -R "$SRC/lib" "$W/lib" && cp -R "$SRC/assets" "$W/assets" && cp "$SRC/pubspec.yaml" "$W/pubspec.yaml"
[ -d "$SRC/test" ] && cp -R "$SRC/test" "$W/test"
cd "$W" && "${FLUTTER:-$HOME/development/flutter/bin/flutter}" pub get > /dev/null && echo "synced to $W"
