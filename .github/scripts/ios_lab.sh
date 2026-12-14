#!/usr/bin/env bash
# Runs ON the iOS lab Mac (see .github/workflows/ios-lab.yml). Drives the booted simulator.
#   build                    incremental Debug build for the simulator
#   launch [args...]         (re)install and launch, e.g. launch -PPDemo YES -PPScreen today
#   rebuild [args...]        build + launch
#   shot [name]              screenshot -> $LAB/shots/<name>.png (prints the path)
#   tree                     on-screen elements as JSON (labels, frames)
#   tap X Y | tap-label TEXT tap a point (points, not pixels) or the first element whose label contains TEXT
#   type TEXT | swipe X1 Y1 X2 Y2 | key home|lock
#   log [minutes]            the app's recent log lines
#   crash                    newest crash report of the app, if any
#   push FILE.json           deliver a simulated push notification to the app
#   open URL                 open a URL (deep links)
#   appearance light|dark    switch the simulator's appearance
set -euo pipefail
LAB="${LAB:-$HOME/lab}"; BUNDLE="${BUNDLE:-org.paperpilot.paperpilot}"
REPO="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
UDID="${UDID:-booted}"
IDB="$LAB/venv/bin/idb"
APP="$REPO/build/Debug-iphonesimulator/PaperPilot.app"
idb_() { "$IDB" "$@" --udid "$UDID"; }

cmd="${1:-help}"; shift || true
case "$cmd" in
  build)
    cd "$REPO"
    set -o pipefail
    xcodebuild -project PaperPilot-iOS/PaperPilot.xcodeproj -target PaperPilot -configuration Debug \
      -sdk iphonesimulator CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES SYMROOT="$REPO/build" \
      > "$LAB/build.log" 2>&1 || true
    grep -E "error:|warning: unre|\*\* BUILD" "$LAB/build.log" | sort -u | head -80 || true
    grep -q "BUILD SUCCEEDED" "$LAB/build.log"
    ;;
  launch)
    xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
    xcrun simctl install "$UDID" "$APP"
    xcrun simctl launch "$UDID" "$BUNDLE" "$@"
    ;;
  rebuild) "$0" build && "$0" launch "$@" ;;
  shot)
    f="$LAB/shots/${1:-shot-$(date +%H%M%S)}.png"
    xcrun simctl io "$UDID" screenshot "$f" >/dev/null 2>&1; echo "$f" ;;
  tree) idb_ ui describe-all --json ;;
  tap) idb_ ui tap "$1" "$2" ;;
  tap-label)
    xy=$(idb_ ui describe-all --json | python3 -c '
import json, sys
want = sys.argv[1].lower()
for e in json.load(sys.stdin):
    lab = (e.get("AXLabel") or "") + " " + (e.get("title") or "")
    if want in lab.lower():
        f = e["frame"]; print(int(f["x"] + f["width"] / 2), int(f["y"] + f["height"] / 2)); break
' "$1")
    [ -n "$xy" ] || { echo "no element with label containing: $1" >&2; exit 1; }
    idb_ ui tap $xy; echo "tapped $1 at $xy" ;;
  type) idb_ ui text "$*" ;;
  swipe) idb_ ui swipe "$1" "$2" "$3" "$4" ;;
  key)
    case "$1" in home) idb_ ui button HOME ;; lock) idb_ ui button LOCK ;; *) echo "home|lock" >&2; exit 2 ;; esac ;;
  log)
    xcrun simctl spawn "$UDID" log show --last "${1:-2}m" --style compact \
      --predicate 'process == "PaperPilot"' 2>/dev/null | tail -200 ;;
  crash)
    f=$(ls -t "$HOME/Library/Logs/DiagnosticReports"/PaperPilot* 2>/dev/null | head -1 || true)
    [ -n "$f" ] && head -120 "$f" || echo "no crash report" ;;
  push) xcrun simctl push "$UDID" "$BUNDLE" "$1" ;;
  open) xcrun simctl openurl "$UDID" "$1" ;;
  appearance) xcrun simctl ui "$UDID" appearance "$1" ;;
  *) sed -n 2,16p "$0" ;;
esac
