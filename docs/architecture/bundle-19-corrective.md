# Bundle 19: mandate corrective pass

Scope: one corrective change set, approved by the Sponsor on 2 December 2026, that fixes what the
engineering review (2 December 2026, `main` at 880df65) found wrong against the Project Mandate.
No new features, no camera activation, no scientific claims, no new runtime dependencies, £0.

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

## Evidence classes

- Host (Linux, CI and local): C++ tests, sanitizers, Python oracle parity, Kotlin JVM tests with
  the real JNI engine.
- macOS (CI): `swift test` including the engine fixture; iOS builds are simulator or unsigned.
- Physical device: only the Sponsor's Bundle 16 iPhone 15 check above. Nothing in this bundle
  has been run on a phone.

## Not done here (later bundles)

- Camera to engine on a phone: decoding stored JPEGs to GRAY8, running registration and stacking
  on a real burst, storing the result next to the untouched original with provenance.
- Phase correlation, adaptive registration (B18.1, `validation/b17/CameraLab.swift`) and focus
  stacking are not yet in the engine.
- Android camera session still runs on the main looper (`StandardCamera.kt`); move it to a
  camera thread when the camera is activated.
- Kotlin and Swift formatter enforcement (ktlint, swift-format) and splitting `MainActivity.kt`.
- `ui-preview.yml` still downloads Gradle directly; switch it to the wrapper.
- `ios-app` CI stays on `macos-26-intel`; return to arm64 when capacity allows.
