#!/bin/zsh
# PetVoice.app 과 PetShow 를 만들고 PetVoice 를 켠다.
# 마이크·음성 인식 권한을 받으려면 앱 형태(.app)여야 해서 여기서 묶는다.
set -e
cd "$(dirname "$0")"
swiftc -O PetShow.swift -o PetShow
swiftc -O subject_mask.swift -o subject_mask
APP=PetVoice.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
swiftc -O PetVoice.swift -o "$APP/Contents/MacOS/PetVoice"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>PetVoice</string>
  <key>CFBundleIdentifier</key><string>local.petcube.petvoice</string>
  <key>CFBundleExecutable</key><string>PetVoice</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>반려동물 이름을 부르는 소리를 들으려고 마이크를 써요.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>이 맥 안에서만 음성을 글자로 바꿔 이름과 명령을 알아들어요.</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
[ -f petvoice.json ] || cat > petvoice.json <<JSON
{ "names": ["희동", "히동", "이동아"], "media": "$PWD", "sitAfter": 40, "sleepAfter": 120 }
JSON
echo "만들었어요. 켜려면: open $PWD/$APP  (기록 보기: open --stdout /tmp/petvoice.log $PWD/$APP)"
