# Bundle 2 verification record (1 December 2026)
Status: foundation increment in development, not a full architecture lock or a restricted closure proposal.

## Executed local tests
A local Linux copy was reconstructed from the public branch and compared to GitHub blob hashes. All seven relevant source files matched exactly. No private data or camera images were used.

| File | Git blob SHA |
|---|---|
| CMakeLists.txt | 4edd4eee04e81b918dccc27056ab0d2aee8e746e |
| core/include/microastra.h | 5f2f59e7632580976bf96348eae41f9d97fbd362 |
| core/src/foundation.cpp | cb1604c496c826d08b90bb257f6648dfb1ef4979 |
| core/tests/foundation_test.c | 1206f21a3de09aaf2f5b14847bdf9292e065e3b6 |
| Package.swift | ae0d12ea9aabdaddb3e44f215be3acf92d5f0947 |
| ios/Sources/Foundation.swift | 65f15e300f0211b66f791da8a1858701bccd693d |
| ios/Tests/FoundationTests.swift | c450718e5a1136657fc25a51864bdd5f48d9d880 |

CMake Release build, GNU C/C++ 14.2.0: passed. CTest foundation_contract: 1/1 passed, including invalid arguments, ABI mismatch, stride/length checks, integer overflow, byte sum and cancellation. Swift 6.2.1 on Linux: swift test, 1/1 XCTest passed (ABI version). iOS-only SwiftUI/AVFoundation code is conditionally excluded on Linux; this is not an iOS app build. Neither native camera path has been tested on a physical device. The test workload is synthetic and tiny, not a scientific or resource benchmark.

## Candidate build and dependency screen
AGP 8.7.3 with Gradle 8.9/JDK 17, compile SDK 35 and NDK 27 candidate configuration: https://developer.android.com/build/releases/past-releases/agp-8-7-0-release-notes . Gradle distribution SHA-256 sourced from https://gradle.org/release-checksums/ ; checksum verification is included in CI. Fixed direct dependency versions are not equivalent to a complete resolved SBOM or security scan.

| Candidate | Preliminary upstream licence | Decision |
|---|---|---|
| Halide | MIT core; additional component notices | Deferred; https://github.com/halide/Halide/blob/main/LICENSE.txt |
| OpenCV | Apache-2.0 current upstream | Deferred; https://github.com/opencv/opencv |
| LiteRT | Apache-2.0 | Benchmark candidate; https://github.com/google-ai-edge/LiteRT/blob/main/LICENSE |
| ONNX Runtime | MIT; third-party notices | Benchmark candidate; https://github.com/microsoft/onnxruntime/blob/main/LICENSE |

No above scientific runtime is linked. Remaining candidates, exact versioned licences, Android resolved transitive components, SDK terms, model/data rights and vulnerability checks require an explicit dependency inventory before approval. No project licence chosen. Do not redistribute font binaries, models or third-party assets without permission.

## Cost and device feasibility
Standard public GitHub-hosted runners are free under the current published policy: https://docs.github.com/en/actions/concepts/billing-and-usage . No larger runners, paid cloud services, purchases or paid signing are authorised. Apple Personal Team permits personal-device testing with Xcode and time-limited provisioning: https://developer.apple.com/help/account/basics/about-your-developer-account/ . Mac access, compatible Xcode, iPhone model/OS and Android test-device access remain unconfirmed. A hosted simulator or host build is not physical installation evidence. Store distribution fees and legal advice remain separate Sponsor decisions.

## Initial applicability and safety screen
Proposed initial jurisdiction UK, not a release-market decision. UK GDPR/data protection design and default assessment if personal data is processed (https://ico.org.uk/for-organisations/uk-gdpr-guidance-and-resources/accountability-and-governance/guide-to-accountability-and-governance/data-protection-by-design-and-by-default/); assess children, retention, lawful basis and DPIA need before capture/release. Current shell does not request capture, location, microphone or network permission, store observations or collect analytics. Future capture requires clear permission rationale, local deletion/export and metadata controls. Platform review rules are distribution conditions, not legislation: https://developer.apple.com/app-store/review/guidelines/ and Google Play policy review pending. WCAG2ICT is informative accessibility guidance (https://www.w3.org/TR/wcag2ict/); verify actual contrast, focus, screen readers, text scaling and touch targets on both platforms. Name/mark clearance: search UK IPO https://www.gov.uk/search-for-trademark and relevant territorial databases, including similar marks and classes; no clearance or filing claimed. No solar viewing or diagnostic intended use. Claims, consumer protection and product-specific legal applicability require review before release. No compliance certification.

## Risk and remaining gates
R2-IP: Sponsor/IP reviewer, before specific potentially overlapping implementation or public disclosure, verify official territorial patent status and applicable claims; no legal clearance assumed.
R2-DEVICE: Sponsor/technical lead, before native build/install and hardware validation, verify platform toolchain and access.
R2-STACK: technical lead, before architecture lock, complete versioned dependency review, CPU/GPU/AI identical-input numerical and resource benchmarks; select only supported variants.
R2-DESIGN: design lead, before brand asset sign-off, finish wordmark, raster/launcher variants including iOS and small-size visual/device checks.
R2-REG: Sponsor/technical lead, before permissioned capture or release, complete applicable privacy/security/accessibility/name/consumer requirements.
R2-BENCH: technical lead, before confirmatory tests, agree device-specific thresholds, input dimensions, comparator, repeat count, uncertainty and resource limits using private B1 protocols. No thresholds locked and no optical benchmark performed.
Governance: PR 1 merged; Sponsor's explicit restricted acceptance still needs recording. PR 2 remains draft. No dependent scientific implementation or final closure before required approvals.
