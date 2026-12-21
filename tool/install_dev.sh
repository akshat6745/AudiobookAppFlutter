#!/bin/zsh
# Builds and installs "Speaking Books Dev" (com.speakingbooks.app.dev) beside
# the store app, pointed at a backend on this Mac (port 8000) over USB.
# Google sign-in needs com.speakingbooks.app.dev + the debug keystore SHA-1
# registered as an Android OAuth client (see .ai-context/CONTEXT.md).
set -e
cd "${0:A:h}/.."
CLIENT_ID=$(grep '^GOOGLE_CLIENT_ID=' ../AudioBookPython/.env | cut -d= -f2- | tr -d '"'"'"' \r')
[[ -z "$CLIENT_ID" ]] && { echo "GOOGLE_CLIENT_ID missing in AudioBookPython/.env"; exit 1; }
flutter build apk --debug --dart-define=API_BASE_URL=http://127.0.0.1:8000 \
  --dart-define=GOOGLE_SERVER_CLIENT_ID="$CLIENT_ID"
adb install -r --user 0 build/app/outputs/flutter-apk/app-debug.apk
adb reverse tcp:8000 tcp:8000
