#!/bin/zsh
# PetVoice 앱과 PetShow 를 만들고, 응용 프로그램 폴더에 설치해서 켠다.
# 켜지면 화면 맨 위 메뉴 막대에 🐾 아이콘이 생긴다 (Dock에는 안 나온다).
# 마이크·음성 인식 권한을 받으려면 앱 형태(.app)여야 해서 여기서 묶는다.
set -e
cd "$(dirname "$0")"
swiftc -O PetShow.swift -o PetShow
swiftc -O subject_mask.swift -o subject_mask

# 설정: 없으면 기본값으로 만든다. 이름을 바꾸면 이 스크립트를 다시 돌리면 된다.
[ -f petvoice.json ] || cat > petvoice.json <<JSON
{ "names": ["희동", "히동", "이동아"], "media": "$PWD", "sitAfter": 40, "sleepAfter": 120 }
JSON

BUILD=$(mktemp -d)
APP="$BUILD/PetVoice.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O PetVoice.swift -o "$APP/Contents/MacOS/PetVoice"
cp petvoice.json "$APP/Contents/Resources/"
cp AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>PetVoice</string>
  <key>CFBundleDisplayName</key><string>PetVoice</string>
  <key>CFBundleIdentifier</key><string>local.petcube.petvoice</string>
  <key>CFBundleExecutable</key><string>PetVoice</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>반려동물 이름을 부르는 소리를 들으려고 마이크를 써요.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>이 맥 안에서만 음성을 글자로 바꿔 이름과 명령을 알아들어요.</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP" >/dev/null 2>&1 || true

# 켜져 있으면 끄고, 응용 프로그램 폴더에 넣는다 (못 쓰면 내 응용 프로그램 폴더).
pkill -x PetVoice 2>/dev/null && sleep 1 || true
DEST=/Applications
[ -w "$DEST" ] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }
rm -rf "$DEST/PetVoice.app"
mv "$APP" "$DEST/"
rm -rf "$BUILD" PetVoice.app   # 예전 방식으로 여기 만들어 둔 앱은 지운다 (두 개가 보이지 않게)
open "$DEST/PetVoice.app"
echo "설치했어요: $DEST/PetVoice.app"
echo "화면 맨 위 메뉴 막대의 🐾 아이콘을 누르면 상태 보기·시험·끄기를 할 수 있어요."
echo "기록: ~/Library/Logs/PetVoice.log"
