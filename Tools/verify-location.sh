#!/bin/bash
# Accepts the ID of a dedicated disposable iOS simulator only. Does not
# change settings on real hardware or in the normal app's simulator sandbox.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
sim="$1"
bundle=com.bephdwyq.Xuyu.locationtests
xcrun simctl list devices booted | grep -F "($sim) (Booted)" >/dev/null
if xcrun simctl get_app_container "$sim" "$bundle" data >/dev/null 2>&1; then echo 'QA bundle already present. Use a clean test simulator.'; exit 2; fi
mkdir -p .build/acceptance .build/screens
xcodebuild -project Xuyu.xcodeproj -scheme Xuyu -configuration Debug -destination "platform=iOS Simulator,id=$sim" \
    -derivedDataPath "$PWD/.build/LocationTest" XUYU_BUNDLE="$bundle" CODE_SIGNING_ALLOWED=NO build >.build/location-build.log 2>&1 || {
    grep -E "warning:|error:|BUILD FAILED" .build/location-build.log |head -10; exit 1; }
app="$PWD/.build/LocationTest/Build/Products/Debug-iphonesimulator/Xuyu.app"
[[ "$(plutil -extract CFBundleIdentifier raw -o - "$app/Info.plist")" = "$bundle" ]]
xcrun simctl install "$sim" "$app"
id=$(uuidgen)
root="$(xcrun simctl get_app_container "$sim" "$bundle" data)/Documents/XuyuAcceptance/$id"
mkdir -p "$root"
echo "$root" >.build/acceptance/location-root
cleanup() {
    if [[ -e "$root/location.log" ]]; then
        cp "$root/location.log" .build/acceptance/location.log
        cat "$root/location.log"
    fi
    xcrun simctl terminate "$sim" "$bundle" 2>/dev/null || true
    xcrun simctl location "$sim" clear 2>/dev/null || true
    xcrun simctl privacy "$sim" reset location-always "$bundle" 2>/dev/null || true
    xcrun simctl uninstall "$sim" "$bundle"
}
trap cleanup EXIT
await_marker() {
    for ((i=0;i<$2;i++)); do
        [[ -f "$root/$1" ]] && return
        if [[ -f "$root/failed" ]]; then echo "Stopped at $1"; return 1;fi
        sleep 1
    done
    echo "Timeout: $1"; return 1
}
home=37.331,-122.069
office=37.331,-122.030
xcrun simctl privacy "$sim" grant location-always "$bundle"
xcrun simctl location "$sim" set "$home"
SIMCTL_CHILD_XUYU_QA_RUN="$id" xcrun simctl launch "$sim" "$bundle"
await_marker home 48
xcrun simctl location "$sim" set "$office"
sleep 2
touch "$root/office"
await_marker monitored 62
echo 'Ready for simulated trip'
sleep 10
xcrun simctl location "$sim" start --speed=16 --interval=1 "$office" "$home"
await_marker passed 323
xcrun simctl io "$sim" screenshot "$PWD/.build/screens/iphone-location.png"
echo 'Verified a virtual route. See test log for the event source.'
