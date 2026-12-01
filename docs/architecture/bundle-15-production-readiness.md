# Bundle 15: restricted engineering readiness and release assessment

## Status and allowed scope
Bundle 14 closed with restrictions; all 20 target/platform and 22 physical-check rows remain NOT_TESTED. This increment prepares a reviewable engineering candidate, not a production release. No device installation, store submission, distribution, scientific activation, final stack approval, OEM disclosure, contact or licensing is authorised. No paid infrastructure. Android and iOS retain equal validation requirements.

## Candidate build procedure
Use the exact PR commit and the existing Foundation contract workflow. Its pinned checkout, SHA-256-verified Gradle and SDK bootstrap, Linux host tests, standard Intel macOS fallback, Swift tests, generated icons and unsigned simulator compilation are retained. CI adds a narrow restricted-readiness guard, negative-control tests and structural inspection of the resulting debug APK and simulator app. Local equivalent commands after the same toolchain setup:

```sh
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build --parallel 2
ctest --test-dir build --output-on-failure
python3 validation/b14/check_pending_baseline.py
python3 validation/b15/check_restricted_readiness.py
python3 -m unittest discover -s validation/b15 -p 'test_*.py'
# Android, from android/ with verified Gradle 9.6.1 and SDK as in CI:
gradle --no-daemon :app:assembleDebug :app:testDebugUnitTest :app:dependencies --configuration debugRuntimeClasspath
# From repo root, on supported macOS with Xcode:
swift test
python3 design/generate_icons.py
xcodebuild -project ios/MicroAstra.xcodeproj -scheme MicroAstra -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/ma-ios CODE_SIGNING_ALLOWED=NO build
python3 validation/b15/inspect_build.py android android/app/build/outputs/apk/debug/app-debug.apk
python3 validation/b15/inspect_build.py ios /tmp/ma-ios/Build/Products/Debug-iphonesimulator/MicroAstra.app
```

The CI workflow is authoritative for all commands including existing benchmarks and Android SDK setup. Hashes identify the exact output inspected, not deterministic reproducibility across builds. Android output is a debug APK, not a signed production AAB. iOS output is a simulator app, not an installable iPhone IPA. No artifact upload or release publishing is added. Structural tests do not verify signing, app execution, native compatibility, security or scientific performance. Record independent device installation and reproducibility checks separately; do not expose package or private evidence before approval.

## Release gate disposition
| Area | Restricted evidence | Outstanding before production |
| --- | --- | --- |
| Regression and packaging | Host tests, build steps, structural fingerprints | Repeatable builds, device installation, lifecycle and runtime acceptance |
| Accessibility | Existing design checks and system text/screen-reader affordances | Physical screen reader, zoom/text scale, contrast, focus, touch and icon mask testing |
| Licensing and IP | Historical dependency screens, no new runtime dependency | Exact complete shipped/build dependency inventory, notices, licences, vulnerabilities, territorial patent claims and disclosure review |
| Regulatory and privacy | Local-only intended prototype, camera switch disabled, no new permissions | Approve target markets, intended use, claims, data flows, applicable law, platform policies, privacy/security and evidence |
| Signing/distribution | Debug APK, unsigned simulator build | Approved signing identities, store accounts and terms, costs, package acceptance and production channel |
| Standalone/OEM | Internal portable C ABI and synthetic conformance | Demonstrator scope, validated device performance, SDK/IP disclosure and commercial readiness; separate Sponsor approval before any external engagement |

No legal or store compliance determination is made. Reassess current rules and official sources for the approved target markets, account/distribution route, privacy/data collection, accessibility and consumer claims before release. No third-party licences are declared cleared by this increment. Intel runner availability and retirement remain infrastructure risks; migrate back to supported arm64 only after evidence-based review and full CI.

## Closure condition
All existing CI commands and new checks must pass on the exact final commit, then restricted development and confirmation audits and Sponsor approval. Release remains disabled; restricted closure is not permission to distribute or claim production readiness. The public pending ledger is intentionally not an acceptance mechanism. All B1–B14 mandatory gates remain outstanding unless independently evidenced and explicitly closed.
