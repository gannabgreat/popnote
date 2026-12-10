#!/bin/zsh
# popnote(옛 이름 체크노트) 빌드·설치(macOS 26+, Xcode Command Line Tools).
#   zsh build.sh            빌드 → ~/Applications/popnote.app, 로그인 때 자동 실행 등록, 바로 켬
#   zsh build.sh --remove   자동 실행 해제 + 앱 삭제
set -eu
D="${0:A:h}"
APP="$HOME/Applications/popnote.app"
LABEL=com.macbook-bot.checknote
PL="$HOME/Library/LaunchAgents/$LABEL.plist"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
pkill -x CheckNote 2>/dev/null || true
if [ "${1:-}" = "--remove" ]; then rm -f "$PL"; rm -rf "$APP"; echo "🗑 popnote 제거(메모 파일은 남김)"; exit 0; fi

mkdir -p "$APP/Contents/MacOS" "$HOME/Library/LaunchAgents"
xcrun swiftc -parse-as-library -O "$D/CheckNote.swift" -o "$APP/Contents/MacOS/CheckNote"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.macbook-bot.checknote</string>
  <key>CFBundleName</key><string>popnote</string>
  <key>CFBundleExecutable</key><string>CheckNote</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppSleepDisabled</key><true/>
</dict></plist>
PLIST
plutil -lint "$APP/Contents/Info.plist" >/dev/null
mkdir -p "$APP/Contents/Resources"; cp "$D/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP" >/dev/null 2>&1

cat > "$PL" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>/usr/bin/open</string><string>-a</string><string>$APP</string></array>
  <key>RunAtLoad</key><true/>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
</dict></plist>
PLIST
plutil -lint "$PL" >/dev/null
launchctl bootstrap "gui/$(id -u)" "$PL"
echo "✅ $APP — 켜짐, 로그인 때 자동으로 켜짐"
