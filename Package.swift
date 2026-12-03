// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "MicroAstraFoundation",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "MicroAstraFoundation", targets: ["MicroAstraFoundation"])],
    targets: [
        .target(name: "MicroAstraCore", path: "core", exclude: ["tests", "imaging"], sources: ["src/foundation.cpp", "src/registration.cpp", "src/measurement.cpp", "src/focus_stack.cpp", "src/counting.cpp", "src/star_stack.cpp"], publicHeadersPath: "include"),
        .target(name: "MicroAstraFoundation", dependencies: ["MicroAstraCore"], path: "ios/Sources"),
        .testTarget(name: "FoundationTests", dependencies: ["MicroAstraFoundation"], path: "ios/Tests")
    ], cxxLanguageStandard: .cxx20
)
