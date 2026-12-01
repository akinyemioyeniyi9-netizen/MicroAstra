# Candidate dependency and capability decisions
Date: 1 December 2026. Proposed restricted foundation baseline, not final technology stack approval.

## Implemented build profile
C++20 standard library, CMake >=3.20, Swift package tools >=5.9, iOS deployment >=16; Android JDK17, Gradle8.9, AGP8.7.3, Kotlin/Compose compiler2.0.21, activity-compose1.9.3, material3 1.3.1, compile/target35, min26, NDK27.0.12077973 and CMake3.22.1. Standard library/toolchain redistribution terms and Android resolved transitive dependency notices remain to be checked before release. Build profile pinned for development reproducibility, not the latest store-compliant selection. Google Play now requires target API36 for new standard phone apps; API35 debug foundation must be upgraded and verified before any Play submission (https://support.google.com/googleplay/android-developer/answer/11926878). Apple SDK and store submission requirements must be checked at release. No publishing approved.

## Upstream licence screen (not version-specific clearance)
| Candidate | Upstream licence / constraint | Decision |
|---|---|---|
| Kotlin / AndroidX | Apache-2.0 generally; component notices | Foundation; audit resolved graph |
| Swift | Apache-2.0 with runtime exception; Apple SDK terms distinct | Foundation; platform terms apply |
| CMake / LLVM | BSD-3-Clause / Apache-2.0 with LLVM exceptions | Build only; audit actual distributions |
| Halide / OpenCV | MIT / Apache-2.0; bundled component terms | Not linked; defer comparative selection |
| Eigen | MPL-2.0, check file-level exceptions | Not linked; evaluate exact release |
| Ceres / PocketFFT | BSD-style / BSD-3-Clause | Not linked; confirm exact release |
| LibRaw | LGPL-2.1 or CDDL-1.0; additional components | Hold pending distribution review; native raw formats first |
| Vulkan / Metal / NEON | API/driver/SDK terms differ | Optional backends, not enabled |
| LiteRT / ONNX Runtime | Apache-2.0 / MIT; third-party notices | No runtime selected; evaluate exact build and delegates |
| Core ML / XNNPACK / OpenCV DNN | Apple SDK / BSD-3-Clause / OpenCV terms | Optional, not linked |
| Astronomy Engine / ERFA | MIT / BSD-3-Clause | Not linked; reference accuracy and version check |
| SQLite / Room | Public-domain core / Apache-2.0 | Not linked; review wrapper and extensions |
| PyTorch / NumPy / SciPy / Astropy | BSD-style upstream, wheel component terms vary | Research only; not redistributed |
| ImageJ/Fiji, Photutils, scikit-image, Astroalign, Astrometry.net, JupyterLab | Mixed upstream and dataset terms | Research-only candidates; individually verify before use |
| Inter / JetBrains Mono | SIL OFL generally | No binaries redistributed; verify exact files before bundling |
| Models / datasets | Independent rights and privacy provenance | No model/data imported or distributed |

Source leads: https://developer.android.com/kotlin ; https://www.swift.org/legal/license.html ; https://libeigen.gitlab.io/pages/licensing_faq/ ; https://ceres-solver.readthedocs.io/latest/ ; https://gitlab.mpcdf.mpg.de/mtr/pocketfft ; https://www.libraw.org/about ; https://github.com/liberfa/erfa ; https://github.com/cosinekitty/astronomy ; https://www.sqlite.org/copyright.html ; https://docs.astropy.org/en/stable/license.html ; other upstream links in verification record. Upstream licences are a screening basis, not a legal conclusion. No versions chosen for inactive scientific dependencies. Before adding one: record exact tag/hash, direct/transitive notices, static/dynamic linking implications, vulnerability scan, model/data rights, platform build results, zero-cost and Sponsor decision. No blanket licence approval or commercial SDK release.

## Capability matrix and fallback
| Capability | Android | iOS | Current decision |
|---|---|---|---|
| Native UI | Compose build candidate | SwiftUI app candidate | Build checks; device interaction untested |
| Shared core | JNI ABI version/flags | Swift C module version/flags | CPU-only reference; no scientific function |
| Camera count | Camera2 enumeration | AVFoundation discovery | Unknown/unavailable gracefully; no camera opened |
| RAW | Reported per camera metadata only | Requires connected AVCapturePhotoOutput | Actual stream not verified; no RAW capture |
| ProRAW | Not applicable | Requires connected compatible source/output | Inactive |
| Exposure, focus, timestamp, motion | Device-dependent | Device-dependent | Not negotiated with live camera |
| Simultaneous multi-camera | Logical grouping and allowed stream combinations | Supported session and resource constraints | No aperture fusion, no assumption of ISP access |
| GPU and AI | Vulkan/NEON/delegate candidates | Metal/Core ML/delegate candidates | Inactive, CPU reference only |
| Calibration, depth, scientific measurement | Not implemented | Not implemented | Inactive, no unsupported claims |

API references: https://developer.android.com/media/camera/camera2/multi-camera ; https://developer.android.com/reference/android/hardware/camera2/CameraCharacteristics ; https://developer.apple.com/documentation/avfoundation/capturing-photos-in-raw-and-apple-proraw-formats . Apple RAW availability must be checked after connecting a video source; no zero-camera or unknown result is a positive capability assertion. Capture remains disabled until permission, privacy, hardware and safety gates.

## Approval boundary
Sponsor may approve a restricted CPU-first interface and native-shell foundation once its applicable build gates pass; it is not approval of all candidate technologies. Any future enabled scientific algorithm requires IP screening, applicable licence/security review and measured scientific evidence. No paid hardware, store distribution, cloud inference or OEM agreement approved.
