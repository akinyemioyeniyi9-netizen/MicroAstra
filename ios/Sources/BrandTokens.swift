// MicroAstra brand tokens. Values mirror design/tokens.json; design/check_design.py fails CI if they drift.
// Platform-neutral (no UIKit/SwiftUI) so the motion policy is covered by `swift test` on macOS.

public enum BrandPalette {
    public static let abyss: UInt32 = 0x07090F
    public static let void: UInt32 = 0x10131C
    public static let nebula: UInt32 = 0x181C29
    public static let lumen: UInt32 = 0xEEF1F7
    public static let mist: UInt32 = 0xF6F7FB
    public static let white: UInt32 = 0xFFFFFF
    public static let ink: UInt32 = 0x0B0E16
    public static let haze: UInt32 = 0xA9B1C3
    public static let slate: UInt32 = 0x525A6B
    public static let microDark: UInt32 = 0x45E0C8
    public static let microLight: UInt32 = 0x00786B
    public static let cosmicDark: UInt32 = 0xA99BFF
    public static let cosmicLight: UInt32 = 0x5B45D6
    public static let hairlineDark: UInt32 = 0x2A3042
    public static let hairlineLight: UInt32 = 0xDDE1EA
}

/// Mark geometry on a 100-unit grid; mirrors design/brand_geometry.py.
public enum BrandGeometry {
    public static let ringRadius = 34.0
    public static let ringWidth = 8.0
    public static let microStart = 100.0
    public static let cosmicStart = 280.0
    public static let arcSweep = 130.0
    public static let tickAngles: [Double] = [120, 140, 160, 180, 200]
    public static let tickLengths: [Double] = [2.5, 3.5, 4.5, 5.5, 6.5]
    public static let tickOuter = 27.0
    public static let tickWidth = 2.2
    public static let starArm = 17.0
    public static let starInner = 3.2
    public static let dotAngle = 75.0
    public static let dotRadius = 3.6
}

public enum BrandMotion {
    public static let launchTotalMs = 2200.0
    public static let apertureConvergeMs = 900.0
    public static let scaleTicksMs = 500.0
    public static let starIgniteMs = 600.0
    public static let opticalSweepMs = 1100.0
    public static let screenTransitionMs = 420.0
    public static let pressScale = 0.97
}

/// Decorative motion follows the system Reduce Motion setting.
public enum MotionPolicy {
    public static func reduced(system: Bool) -> Bool { system }
    public static func transitionSeconds(system: Bool) -> Double {
        reduced(system: system) ? 0 : BrandMotion.screenTransitionMs / 1000
    }
}

/// Launch choreography as pure functions of elapsed time, shared by the SwiftUI renderer and tests.
public struct LaunchFrame: Equatable {
    public let aperture: Double
    public let ticks: Double
    public let star: Double
    public let sweep: Double
    public let wordmark: Double
    public init(aperture: Double, ticks: Double, star: Double, sweep: Double, wordmark: Double) {
        self.aperture = aperture; self.ticks = ticks; self.star = star; self.sweep = sweep; self.wordmark = wordmark
    }
}

public enum LaunchTimeline {
    private static func phase(_ t: Double, _ start: Double, _ length: Double) -> Double { min(max((t - start) / length, 0), 1) }
    private static func easeOutCubic(_ x: Double) -> Double { let i = 1 - x; return 1 - i * i * i }

    public static func frame(elapsedMs: Double) -> LaunchFrame {
        let t = elapsedMs.isFinite ? min(max(elapsedMs, 0), BrandMotion.launchTotalMs) : 0
        return LaunchFrame(
            aperture: easeOutCubic(phase(t, 0, BrandMotion.apertureConvergeMs)),
            ticks: easeOutCubic(phase(t, 450, BrandMotion.scaleTicksMs)),
            star: easeOutCubic(phase(t, 750, BrandMotion.starIgniteMs)),
            sweep: phase(t, 900, BrandMotion.opticalSweepMs),
            wordmark: easeOutCubic(phase(t, 1250, 650))
        )
    }

    public static var complete: LaunchFrame { frame(elapsedMs: BrandMotion.launchTotalMs) }
}
