#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
kind="${1:-simulator}"
case "$kind" in
  simulator) dest='generic/platform=iOS Simulator'; mode=Debug ;;
  device) dest='generic/platform=iOS'; mode=Release ;;
  *) echo 'use simulator or device'; exit 2 ;;
esac
mkdir -p .build
xcodebuild -project Xuyu.xcodeproj -scheme Xuyu -configuration "$mode" -destination "$dest" \
  -derivedDataPath "$PWD/.build/Derived" CODE_SIGNING_ALLOWED=NO build > ".build/ios-$kind.log" 2>&1 || {
  grep -E 'error:|warning:|BUILD FAILED' ".build/ios-$kind.log" | tail -45
  exit 1
}
grep -E 'warning:|BUILD SUCCEEDED' ".build/ios-$kind.log" | tail -30
