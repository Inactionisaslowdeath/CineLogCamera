# CineLog Camera Lab

An iPhone camera diagnostic app using SwiftUI and AVFoundation. Choose a physical lens, inspect the device's advertised modes and compare them with an actual video data buffer. Capture a native QuickTime reference movie and inspect its video, audio and color tags.

The probe and the movie recorder run sequentially. A pixel buffer observation only describes the probe. The app does not apply a custom log curve. Hardware capabilities and recording quality require a physical device test.

Version 0.2.0 adds an opt-in **4K30 HLG** experiment on the rear main camera. It requests x420 in HLG BT.2020, checks 12 time-ordered UHD buffers, then requests HEVC with the same camera settings. Open Camera Lab for the probe results and Last clip for the saved file header. Keep the matching MOV and TXT for independent decoding. Choose Native to return to automatic capture.

## Build

The Camera Lab iOS workflow runs portable tests and builds an **unsigned** IPA on macOS. It encrypts the archive to the developer's public certificate before upload. No Apple credentials or provisioning profiles are used. An unsigned archive cannot launch on an iPhone. For your own build, use the local commands below or replace the artifact recipient certificate in your fork.

On a Mac with full Xcode selected, Python 3 and [xtool](https://github.com/xtool-org/xtool) installed, run these commands from the checkout.

```sh
swift test
bash Scripts/build_xtool.sh
```

The script stages a SwiftPM app in `.build/xtool-app` and verifies the resulting `.build/CineLogCamera-unsigned.ipa`. The root Swift package tests LabCore separately.

## Personal device test

Open CineLogCamera.xcodeproj in Xcode. Choose an Apple development team, enable automatic signing and select an available bundle identifier for your own builds. Choose your paired iPhone running iOS 16 or later and run. Follow Apple's [personal team instructions](https://developer.apple.com/help/account/basics/about-your-developer-account).

Allow the camera and optionally the microphone. Switch between lenses and check Camera Lab for a delivered frame. Record a short take with motion, stop and play Last clip. The app saves a MOV and matching text report under Files → On My iPhone. Keep your footage, device details and signing material out of this repository.
