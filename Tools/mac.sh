#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/cache/clang .build/AppIcon.iconset dist
export CLANG_MODULE_CACHE_PATH="$PWD/.build/cache/clang"
./Tools/swift.sh build -c release --product XuyuMac
if [[ ! -s Assets/AppIcon.icns || ! -s Assets/Assets.xcassets/AppIcon.appiconset/Xuyu.png || Tools/Icon.swift -nt Assets/AppIcon.icns ]]; then
    swift Tools/Icon.swift
    iconutil -c icns .build/AppIcon.iconset -o Assets/AppIcon.icns
fi
APP="$PWD/dist/须臾.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp LICENSE "$APP/Contents/Resources/LICENSE"
cp .build/release/XuyuMac "$APP/Contents/MacOS/XuyuMac"
cp Config/Mac-Info.plist "$APP/Contents/Info.plist"
cp Assets/AppIcon.icns "$APP/Contents/Resources/"
python3 Tools/guide.py
cp dist/须臾使用指南.html "$APP/Contents/Resources/Guide.html"
for item in dist/快捷指令/须臾·*.shortcut; do
    [[ -f "$item" && ! -L "$item" ]] || continue
    mkdir -p "$APP/Contents/Resources/Shortcuts"
    cp "$item" "$APP/Contents/Resources/Shortcuts/"
done
plutil -lint "$APP/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict --verbose=2 "$APP"
ditto -c -k --keepParent "$APP" dist/须臾-Mac.zip
echo "$APP"
