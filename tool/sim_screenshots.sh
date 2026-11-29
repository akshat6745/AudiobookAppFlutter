#!/bin/zsh
# Run the app on the local iOS Simulator and capture screenshots.
#
#   zsh tool/sim_screenshots.sh run            # boot iPhone 17 Pro + flutter run (first build is slow)
#   zsh tool/sim_screenshots.sh shot library   # save docs/screenshots/library.png from the booted sim
#
# Log in inside the simulator window yourself; nothing here touches credentials.
set -euo pipefail
cd "$(dirname "$0")/.."

DEVICE_NAME="iPhone 17 Pro"
OUT_DIR="docs/screenshots"

udid() {
  xcrun simctl list devices available | grep -F "$DEVICE_NAME (" | head -1 \
    | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/'
}

case "${1:-}" in
  run)
    # This Mac has frozen near its RAM limit before: refuse to start the
    # Xcode build + simulator when memory is already tight.
    free_pct=$(memory_pressure | awk -F': ' '/free percentage/ {gsub("%","",$2); print $2}')
    if (( free_pct < 25 )); then
      echo "Only ${free_pct}% memory free; close some apps first." >&2
      exit 1
    fi
    id=$(udid)
    [[ -z "$id" ]] && { echo "Simulator '$DEVICE_NAME' not found" >&2; exit 1; }
    xcrun simctl boot "$id" 2>/dev/null || true   # already booted is fine
    open -a Simulator
    # Google sign-in needs the web client ID (read, never printed); password
    # login works without it.
    CLIENT_ID=$(grep '^GOOGLE_CLIENT_ID=' ../AudioBookPython/.env 2>/dev/null \
      | cut -d= -f2- | tr -d '"'"'"' \r' || true)
    flutter run -d "$id" --dart-define=GOOGLE_SERVER_CLIENT_ID="$CLIENT_ID"
    ;;
  shot)
    name="${2:?usage: shot <name>}"
    mkdir -p "$OUT_DIR"
    xcrun simctl io booted screenshot "$OUT_DIR/$name.png"
    echo "saved $OUT_DIR/$name.png"
    ;;
  *)
    sed -n '2,7p' "$0"
    exit 1
    ;;
esac
