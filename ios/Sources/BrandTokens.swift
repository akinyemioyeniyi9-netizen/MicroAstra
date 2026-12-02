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

/// Focal Eye mark geometry on a 100-unit grid; mirrors design/brand_geometry.py.
public enum BrandGeometry {
    public static let axisY = 50.0
    public static let cellX = 14.0
    public static let cellRadius = 5.0
    public static let cellWidth = 2.0
    public static let nucleusRadius = 2.0
    public static let lensX = 41.0
    public static let lensHalfHeight = 26.0
    public static let lensHalfThickness = 6.5
    public static let lensWidth = 2.4
    public static let lensFill = 0.22
    public static let starX = 85.0
    public static let starArm = 9.0
    public static let starInner = 2.2
    public static let rayWidth = 1.6
    public static let rayOffsets: [Double] = [-22, -10, 0, 10, 22]
    /// Radius of each lens face (the lens is the overlap of two equal circles).
    public static let lensRadius = (lensHalfHeight * lensHalfHeight + lensHalfThickness * lensHalfThickness) / (2 * lensHalfThickness)
}

public enum BrandMotion {
    public static let launchTotalMs = 2200.0
    public static let cellMs = 400.0
    public static let raysMs = 500.0
    public static let lensMs = 450.0
    public static let focusMs = 650.0
    public static let starIgniteMs = 450.0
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
/// The light travels in order: cell appears, rays reach the lens, the lens forms, rays focus, the star ignites.
public struct LaunchFrame: Equatable {
    public let cell: Double
    public let near: Double
    public let lens: Double
    public let far: Double
    public let star: Double
    public let wordmark: Double
    public init(cell: Double, near: Double, lens: Double, far: Double, star: Double, wordmark: Double) {
        self.cell = cell; self.near = near; self.lens = lens; self.far = far; self.star = star; self.wordmark = wordmark
    }
}

public enum LaunchTimeline {
    private static func phase(_ t: Double, _ start: Double, _ length: Double) -> Double { min(max((t - start) / length, 0), 1) }
    private static func easeOutCubic(_ x: Double) -> Double { let i = 1 - x; return 1 - i * i * i }

    public static func frame(elapsedMs: Double) -> LaunchFrame {
        let t = elapsedMs.isFinite ? min(max(elapsedMs, 0), BrandMotion.launchTotalMs) : 0
        return LaunchFrame(
            cell: easeOutCubic(phase(t, 0, BrandMotion.cellMs)),
            near: easeOutCubic(phase(t, 300, BrandMotion.raysMs)),
            lens: easeOutCubic(phase(t, 550, BrandMotion.lensMs)),
            far: easeOutCubic(phase(t, 850, BrandMotion.focusMs)),
            star: easeOutCubic(phase(t, 1350, BrandMotion.starIgniteMs)),
            wordmark: easeOutCubic(phase(t, 1550, 650))
        )
    }

    public static var complete: LaunchFrame { frame(elapsedMs: BrandMotion.launchTotalMs) }
}
