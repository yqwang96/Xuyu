#!/bin/bash
# Only use a dedicated, already booted simulator. Pass its UDID explicitly.
set -euo pipefail
cd "$(dirname "$0")/.."
sim="$1"
[[ -n "$sim" ]] || exit 2
if [[ "$#" == 1 ]]; then
    ./Tools/swift.sh build
    ./Tools/ios.sh simulator
fi
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
app="$PWD/.build/Derived/Build/Products/Debug-iphonesimulator/Xuyu.app"
bundle="$(plutil -extract CFBundleIdentifier raw -o - "$app/Info.plist")"
xcrun simctl list devices booted | grep -F "($sim) (Booted)" >/dev/null
xcrun simctl terminate "$sim" "$bundle" 2>/dev/null || true
xcrun simctl install "$sim" "$app"
where="$(xcrun simctl get_app_container "$sim" "$bundle" data)"
id="$(uuidgen)"
root="$where/Documents/XuyuAcceptance/$id"
mkdir -p "$root" .build/screens .build/acceptance
log="$PWD/.build/acceptance"
printf '%s\n' "$root" > "$log/latest"
mac="$PWD/.build/debug/XuyuMac"
"$mac" --handoff-check "$root" > "$log/mac.log" 2>&1 &
pid=$!
cleanup() {
    if [[ -e "$root/phone.log" ]]; then cp "$root/phone.log" "$log/phone.log"; cat "$root/phone.log"; fi
    cat "$log/mac.log"
    if kill -0 "$pid" 2>/dev/null; then kill "$pid" 2>/dev/null || true; fi
    if [[ -e "$root/link" ]]; then rm -f "$root/link"; fi
    xcrun simctl terminate "$sim" "$bundle" 2>/dev/null || true
}
trap cleanup EXIT
await_marker() {
    for ((i=0;i<360;i++)); do
        [[ -f "$root/$1" ]] && return
        if [[ -f "$root/failed" ]] || ! kill -0 "$pid" 2>/dev/null; then echo "Stopped at $1"; return 1;fi
        sleep 0.10
    done
    echo "Timeout waiting for $1";return 1
}
await_marker link
SIMCTL_CHILD_XUYU_QA_RUN="$id" xcrun simctl launch --terminate-running-process "$sim" "$bundle"
await_marker hint
sleep 0.8
xcrun simctl io "$sim" screenshot "$PWD/.build/screens/iphone-review.png"
touch "$root/continue"
await_marker passed
wait "$pid"
grep -q 'PASS' "$log/mac.log" && grep -q 'PASS' "$root/phone.log"
echo "Verified paired local connection and folder round trip."
