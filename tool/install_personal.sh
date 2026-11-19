#!/bin/zsh
# Builds the Flutter app locally (with Google sign-in configured) and installs it
# ONLY into the personal profile (Android user 0).
set -e
cd "${0:A:h}/.."

if ! command -v flutter >/dev/null; then
  brew install --cask flutter          # ~1.5 GB download, one time
fi
export JAVA_HOME="/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home"  # brew install openjdk@17
flutter config --jdk-dir "$JAVA_HOME" >/dev/null
flutter config --android-sdk "$HOME/Library/Android/sdk" >/dev/null

# Web OAuth client ID, read from the backend's .env (never printed).
CLIENT_ID=$(grep '^GOOGLE_CLIENT_ID=' ../AudioBookPython/.env | cut -d= -f2- | tr -d '"'"'"' \r')
[[ -z "$CLIENT_ID" ]] && { echo "GOOGLE_CLIENT_ID missing in AudioBookPython/.env"; exit 1; }

flutter pub get
flutter test test/audio_interruption_test.dart test/auth_google_test.dart 2>&1 | tail -3
flutter build apk --release --dart-define=GOOGLE_SERVER_CLIENT_ID="$CLIENT_ID"

adb install -r --user 0 build/app/outputs/flutter-apk/app-release.apk

echo -n "personal (0): "; adb shell pm list packages --user 0 | grep -c com.speakingbooks.app || true
echo -n "work (10):    "; adb shell pm list packages --user 10 | grep -c com.speakingbooks.app || true
