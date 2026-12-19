# CineLog Camera Lab

An iPhone camera diagnostic app using SwiftUI and AVFoundation. Choose a physical lens, inspect the device's advertised modes and compare them with an actual video data buffer. Capture a native QuickTime reference movie and inspect its video, audio and color tags.

The probe and the movie recorder run sequentially. A pixel buffer observation only describes the probe. The app does not apply a custom log curve. Hardware capabilities and recording quality require a physical device test.

Version 0.2.0 adds an opt-in **4K30 HLG** experiment on the rear main camera. It requests x420 in HLG BT.2020, checks 12 time-ordered UHD buffers, then requests HEVC with the same camera settings. Open Camera Lab for the probe results and Last clip for the saved file header. Keep the matching MOV and TXT for independent decoding. Choose Native to return to automatic capture.

## Automated shutter sweep · 0.4.0

Support the phone under steady lighting. Choose **4K30 HLG**, wait for 12/12 and let focus and white balance settle. Select **Shutter sweep → Start sweep**. Keep the app open for about 75 seconds. The app locks the current focus and white balance, requests ISO 34 and records seven eight-second movies. It waits two seconds after each adjustment.

The sequence uses 1/60, 1/30, 1/120, 1/250, 1/500, 1/1000 and 1/60 s. Use **Cancel sweep** to stop early. Completed clips remain in Files. Check the run ID and step in each TXT alongside the MOV and CSV. A completed run leaves the locks enabled at the final setting. Use **Controls → Reset to Auto** to release them.

## Manual controls · 0.3.0

Choose the lens and mode first. Open **Controls** when the preview is ready. **Lock current** fills in the supported settings. Adjust ISO, shutter, RGB gains or lens position and tap **Apply**. Each switch can also be used independently. The shutter ceiling follows the frame duration. White balance gains are normalized to a minimum channel of one. Apply waits for hardware completion. Inspect the readback before recording. **Reset to Auto**, lens changes, mode changes and session restarts restore automatic operation.

Save the MOV, TXT and CSV together. CSV rows include start, half-second samples and end, measured values, target values for enabled locks, Unix and elapsed seconds, recorded movie duration where available, active frame durations, stabilization and thermal state. Samples describe device state at polling time. They are independent of individual video frame timestamps. Drift flags compare against the first readback with a 1% tolerance for ISO, duration and white balance gains, or 0.01 lens position. Check actual values against the targets as well.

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
