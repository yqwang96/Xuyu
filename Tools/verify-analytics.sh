#!/bin/bash
# Use a dedicated booted simulator. The editor saves to a temporary journal,
# while the device and statistics screens use in-memory fixtures.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
sim="$1"
xcrun simctl list devices booted | grep -F "($sim) (Booted)" >/dev/null
mkdir -p .build
log="$PWD/.build/analytics-ui.log"
xcodebuild -project Xuyu.xcodeproj -scheme Xuyu -configuration Debug -destination "platform=iOS Simulator,id=$sim" \
  -derivedDataPath "$PWD/.build/Derived" -parallel-testing-enabled NO -maximum-concurrent-test-simulator-destinations 1 \
  -only-testing:XuyuUITests test >"$log" 2>&1 || {
    grep -E 'error:|warning:|failed|TEST FAILED|Testing failed' "$log" | tail -30
    exit 1
  }
grep -E 'Test Case.*passed|TEST SUCCEEDED|Executed .*tests' "$log" | tail -20
