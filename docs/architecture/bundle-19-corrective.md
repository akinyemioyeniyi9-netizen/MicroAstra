# Bundle 19: mandate corrective pass

Scope: one corrective change set, approved by the Sponsor on 2 December 2026, that fixes what the
engineering review (2 December 2026, `main` at 880df65) found wrong against the Project Mandate.
On 3 December 2026 the Sponsor extended the same pull request to the full capture path on both
phones (live camera, shared engine, saved result). No scientific claims, no new runtime
dependencies, £0. The camera turns on in development builds only, and only when the Sponsor
merges (see item 9).

## What changed

1. **Shared C++ engine does real work.** `core/src/registration.cpp` adds integer-translation
   registration (`ma_register_translation_gray8`) and aligned mean stacking
   (`ma_aligned_stack_gray8`), ported from the B18 Python reference. ABI v1 is extended, not
   changed. The Python module stays as the test oracle (`validation/b18/test_engine_parity.py`).
2. **Both apps bind the same engine.** Android through JNI (`EngineBridge.kt`, `bridge.cpp`), iOS
   through Swift (`ios/Sources/Foundation.swift`). Both run the same synthetic fixture
   (`shared/conformance/engine_registration.json`) in their unit tests; Android's JVM tests load a
   desktop build of the real JNI bridge.
3. **Shared behaviour fixtures.** `shared/conformance/app_logic.json` holds cases both apps must
   pass. They exposed three real divergences, now fixed: iOS accepted fractional ISO and exposure,
   iOS byte sizes used a locale formatter with different rounding, Android notes could split a
   combining accent. Tests that only asserted hard-coded `false` were removed or folded into one
   cross-platform restriction check.
4. **Gates block unsafe releases, not progress.** See the docstring of
   `validation/b15/check_restricted_readiness.py`. Release, distribution, OEM disclosure, final
   stack and extra spend stay impossible. Release builds can never open the camera. Development
   builds can only once `camera_activation_authorised` is set by the Sponsor. Device results can
   now be recorded, including failures, but only with evidence.
5. **Bundle 16 iPhone results recorded** in `validation/b16/iphone_device_results.json`: 18/20
   passed, light and dark appearance FAILED, accessibility NOT_TESTED. The build hashes were not
   in the report and are recorded as missing, not guessed.
6. **iOS camera switch is a build setting** (`MA_CAPTURE_VALIDATION_ENABLED` per configuration),
   like Android's per-build-type switch, and the built app and IPA inspectors check it.
7. **No file or image work on the main thread** for listing, thumbnail decoding, saving or
   deleting on either platform.
8. **Tooling.** Gradle wrapper (checksum-pinned), `.editorconfig`, `.clang-format` (enforced in CI
   on all C and C++), `ruff.toml` (Pyflakes on all Python except the archived B2 scripts),
   Android Lint in CI, an ASan/UBSan job, `age` pinned by SHA-256 in the two delivery workflows,
   and the B18 checks running on every pull request.
9. **Capture path on both phones (3 December 2026).**
   - Engine: `ma_burst_stack_gray8` registers handheld bursts in two levels (4x box-reduced
     coarse pass, then full-resolution refinement, radius 4 each, up to ±20 px in total) and
     mean-stacks the overlap. Python oracle parity and a shared fixture
     (`shared/conformance/engine_burst.json`) run on host, Android JVM and Swift.
   - Shared rules (`CaptureLogic.kt` / `.swift`, cases in `app_logic.json`): capture modes,
     BT.601 integer grey working copy (longest side 1024), lens choice (Microscope: closest
     focus; Telescope: longest focal length), camera start gate, and byte-identical
     provenance JSON (`microastra.result.v1`).
   - Storage: one result set per capture (`<name>.result/` with every original JPEG unchanged,
     `result.png` when stacked, `provenance.json`), committed by rename; one delete removes it.
   - Android: `BurstCamera.kt` (Camera2 on its own thread, JPEG burst, 1x/2x digital crop),
     `ResultProcessor.kt`, `CaptureFlow.kt`. iOS: `BurstCamera` in `StandardCamera.swift`
     (AVFoundation, sequential JPEG captures), `ResultProcessor.swift` (also run by `swift
     test`), `CaptureFlow.swift`.
   - Screens follow the mock-ups: mode, Sun check before every Telescope camera session, live
     camera with preview and shutter on one non-scrolling screen, result, Laboratory grid.
   - Gate: debug builds carry the camera under `camera_activation_record` in
     `validation/b15/restricted_readiness.json` (development builds only, Sponsor, effective on
     merge). Release builds stay off; the checks still fail closed.

## Evidence classes

- Host (Linux, CI and local): C++ tests, sanitizers, Python oracle parity, Kotlin JVM tests with
  the real JNI engine.
- macOS (CI): `swift test` including the engine fixture; iOS builds are simulator or unsigned.
- Simulator and emulator (CI): screenshots of every screen, including the Sun check, the camera
  layout with a labelled placeholder, and a result screen made by the real engine from a labelled
  synthetic pattern. Simulators and CI emulators have no usable camera.
- Physical device: only the Sponsor's Bundle 16 iPhone 15 check above. Nothing in this bundle
  has been run on a phone; the live camera, burst capture, stacking of real frames, saving and
  deleting all need the Sponsor's phone checks listed in the pull request.

## Not done here (later bundles)

- Phase correlation, adaptive registration (B18.1, `validation/b17/CameraLab.swift`) and focus
  stacking are not yet in the engine.
- RAW capture, manual focus and exposure, torch, video, focus stacking, sub-pixel or rotation
  registration, calibration and measurement, celestial identification and AI are not built.
- Kotlin and Swift formatter enforcement (ktlint, swift-format) and splitting `MainActivity.kt`.
- `ui-preview.yml` still downloads Gradle directly; switch it to the wrapper.
- `ios-app` CI stays on `macos-26-intel`; return to arm64 when capacity allows.

## Sponsor-authorised private pre-merge iPhone validation (5 December 2026)

The Sponsor directed physical testing before merge. The existing encrypted personal preview workflow allows the PR25 branch only for the repository owner's manual dispatch, with exact reviewed SHA and personal-only confirmation, and retains its private encryption and package checks. This is a narrow delivery exception to the earlier effective-on-merge wording, not production or scientific activation. Release camera remains disabled. Physical tests and measured performance remain NOT TESTED until the Sponsor reports results. No OpenCV production integration is claimed by this change.
