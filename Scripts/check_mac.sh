#!/bin/bash
# Run from a checkout on a Mac with Xcode selected.
set -euo pipefail
cd "$(dirname "$0")/.."
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
swift test
derived="$PWD/.build/ios"
xcodebuild -project CineLogCamera.xcodeproj -scheme CineLogCamera \
  -configuration Debug -destination 'generic/platform=iOS' \
  -derivedDataPath "$derived" CODE_SIGNING_ALLOWED=NO build
app="$derived/Build/Products/Debug-iphoneos/CineLogCamera.app"
test -x "$app/CineLogCamera"
plutil -lint "$app/Info.plist" "$app/PrivacyInfo.xcprivacy"
for key in NSCameraUsageDescription NSMicrophoneUsageDescription; do
  value="$(plutil -extract "$key" raw "$app/Info.plist")"
  test -n "$value"
done
for key in UIFileSharingEnabled LSSupportsOpeningDocumentsInPlace; do
  value="$(plutil -extract "$key" raw "$app/Info.plist")"
  test "$value" = true || test "$value" = 1
done
echo "Swift tests and unsigned iOS build passed. Device signing and capture still need verification."
