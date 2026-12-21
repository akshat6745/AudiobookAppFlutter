cd /Users/akshatthegreat/Downloads/Projects/AudiobookAppFlutter
CID=$(grep '^GOOGLE_CLIENT_ID=' ../AudioBookPython/.env | cut -d= -f2- | tr -d '"'"'"' \r')
/opt/homebrew/bin/flutter build apk --profile --target-platform android-arm64 --dart-define=API_BASE_URL=http://127.0.0.1:8000 --dart-define=GOOGLE_SERVER_CLIENT_ID="$CID"; echo EXIT $?
