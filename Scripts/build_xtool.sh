#!/bin/bash
# Uses the Xcode SDK on a Mac. Never signs in or modifies signing profiles.
set -euo pipefail
cd "$(dirname "$0")/.."
xcrun --sdk iphoneos --show-sdk-version
xtool --version
python3 Scripts/prepare_xtool.py
(
  cd .build/xtool-app
  xtool dev build --configuration release --ipa
)
ipa=.build/xtool-app/xtool/CineLogCamera.ipa
python3 Scripts/check_ipa.py "$ipa"
cp "$ipa" .build/CineLogCamera-unsigned.ipa
shasum -a 256 .build/CineLogCamera-unsigned.ipa
