# Camera layout and MA Camera Lab: development audit

Scope: PR 17 follow-up to the Sponsor's confirmation audit (2 December 2026). Two findings:
1. MA Camera Lab (Bundle 17, separate app) needed assessment and correction.
2. In InstrumentStudio the capture button sat below the viewer, source strip and display controls, so the live
   preview and capture were not visible together during camera operation.

## Findings on the previous Camera Lab screen
- One long scrolling form with system styling, not the Focal Eye brand.
- The 280-point live preview sat between Start/Stop and the manual fields; capture came after the focus, ISO and
  exposure fields, so on iPhone 15 the preview and capture could not both be on screen when manual controls were shown.
- Decimal keyboards had no Done key, so after typing a value the keyboard covered the capture button.
- Stop was above the preview, away from capture.

## Changes
Instrument screens (iOS and Android):
- While a camera is starting or running, the screen switches to a non-scrolling camera layout: safety banner, live
  preview taking the remaining height (at least 160 pt/dp), and a fixed 88-pt capture bar with Stop, a 72-pt shutter
  and the status. The banner and bar stop growing at the largest standard text size so the bar is never pushed off.
- With the camera off, the browse layout is unchanged.
- Android instrument screens no longer sit inside the outer scroll container; they scroll themselves only in browse mode.

MA Camera Lab:
- Focal Eye palette in light and dark, following the system appearance.
- Setup screen: consent, segmented lens picker, Start, status, and local records.
- Camera screen: compact safety line, optional manual panel above the preview, live preview, status, and a fixed
  capture bar (Stop, shutter, manual toggle with record count). It does not scroll. The keyboard overlays the bottom
  instead of reflowing the screen, has a Done key, and capture dismisses it.
- Capture, storage, permission, lifecycle, two-minute limit, record limits and hashing are unchanged.

## Preserved
- `captureValidationEnabled = false` (iOS) and `CAPTURE_VALIDATION_ENABLED=false` (Android). The main app camera still
  cannot open.
- Bundle 14/15/16/17/18 validators, the Bundle 16 encrypted IPA workflow and the Camera Lab encrypted workflow are
  untouched. The Camera Lab bundle id, permissions and package inspection are unchanged.
- No new dependencies or paid services.

## Regression tests (automated)
- `ios/Tests/CaptureLayoutTests.swift` and `android/.../CaptureLayoutTest.kt`: camera layout switches on as soon as a
  camera starts; banner, preview and bar fit without scrolling on small, medium and large phones at default and large
  text; shutter meets touch-target size; too-small or invalid space is reported.
- `validation/b17/tests/main.swift` (run by `build_camera_lab.sh`): the same contract for Camera Lab, including the
  manual panel.
- `design/check_design.py`: the camera layouts contain the preview and capture bar and no scroll container, Android
  instrument screens are not wrapped in an outer scroll, and every screenshot hook is debug or simulator only.

## Runtime visual evidence: simulator and emulator only
Screenshots come from CI run on commit 8979476 (iPhone simulator on macOS 15 Intel, Android 15 emulator, Pixel 7
profile). The simulator and emulator have no camera, so the camera layout is shown with a debug or simulator-only hook.
The hook draws a labelled placeholder ("Camera layout preview · No camera is running") and never starts a capture
session. The shutter is shown disabled, as it is when no camera is ready.
- `screens/iphone-camera-layout.jpg`, `screens/android-camera-layout.jpg`: dark, light and largest text.
- `screens/cameralab-dark.jpg`, `screens/cameralab-light-largest-text.jpg`: setup, camera and manual panel.

## Not yet verified on a physical device
No step below has been run on hardware. Each needs the Sponsor's iPhone 15 test:
- A live camera feed and the shutter on one screen in MA Camera Lab, for each rear lens.
- Typing manual values with the keyboard, pressing Done, then capturing.
- VoiceOver order (safety, preview, Stop, shutter, manual) and larger text on the device.
- Light and dark appearance on the device.
- The main MicroAstra camera layout. It cannot be checked on a device until the camera gate is lifted through
  governance, so it stays verified by simulator layout only.
