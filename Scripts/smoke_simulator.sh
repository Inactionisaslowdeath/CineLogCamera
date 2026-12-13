#!/bin/bash
# Creates a disposable simulator on the CI Mac. No pairing or camera grants.
set -euo pipefail
cd "$(dirname "$0")/.."
runtime=$(xcrun simctl list runtimes available -j | python3 -c '
import json, sys
ios = [r for r in json.load(sys.stdin)["runtimes"] if ".iOS-" in r["identifier"] and r["isAvailable"]]
print(max(ios, key=lambda r: tuple(map(int, r["version"].split("."))))["identifier"])
')
echo "Testing iPhone 14 on $runtime"
device=$(xcrun simctl create CineLogSmoke com.apple.CoreSimulator.SimDeviceType.iPhone-14 "$runtime")
trap 'xcrun simctl delete "$device"' EXIT
xcrun simctl boot "$device"
xcodebuild -quiet -project CineLogCamera.xcodeproj -scheme CineLogCamera \
  -configuration Debug -destination "platform=iOS Simulator,id=$device" \
  -derivedDataPath "$PWD/.build/simulator" build
app="$PWD/.build/simulator/Build/Products/Debug-iphonesimulator/CineLogCamera.app"
bundle=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
result=$(xcrun simctl launch "$device" "$bundle")
echo "$result"
pid=${result##* }
[[ "$pid" =~ ^[0-9]+$ ]]
sleep 10
test "$(ps -p "$pid" -o comm= | sed 's|.*/||')" = "CineLogCamera"
echo "Camera Lab stayed running for 10 seconds. Physical camera testing remains pending."
