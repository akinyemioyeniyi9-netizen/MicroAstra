import Foundation

/// B21 capture plans shared with Android through shared/conformance/focus_video_logic.json.
///
/// Focus sweep: N focus positions evenly spaced between two ends, used to capture a focus stack.
/// iOS uses a normalised lens position (0...1, AVCaptureDevice.setFocusModeLocked(lensPosition:));
/// Android uses diopters. Neither is a calibrated distance.
public enum FocusSweep {
    public static let minFrames = 2
    public static let maxFrames = 16

    /// Evenly spaced positions from `start` to `end` inclusive, rounded to 4 decimals. Empty if count is out of range.
    public static func positions(start: Double, end: Double, count: Int) -> [Double] {
        guard (minFrames...maxFrames).contains(count), start.isFinite, end.isFinite else { return [] }
        return (0..<count).map { i in round4(start + (end - start) * Double(i) / Double(count - 1)) }
    }

    /// Android-equivalent diopter plan, kept here so both platforms run the same conformance cases.
    public static func androidDiopters(minimumFocus: Double, far: Double, count: Int) -> [Double] {
        guard minimumFocus > 0 else { return [] }
        return positions(start: minimumFocus, end: min(max(far, 0), minimumFocus), count: count)
    }

    /// Sweep of `count` positions centred on the current focus `centre`, `halfWidth` either side, clamped to the lens
    /// range and ordered from the `nearest` end to the `farthest` end (whichever unit the platform uses). Empty if the
    /// count is out of range or the half width is not positive.
    public static func around(centre: Double, nearest: Double, farthest: Double, halfWidth: Double, count: Int) -> [Double] {
        guard halfWidth > 0, centre.isFinite, nearest.isFinite, farthest.isFinite else { return [] }
        let lo = min(nearest, farthest), hi = max(nearest, farthest)
        let toNear: Double = nearest >= farthest ? 1 : -1
        func clamp(_ v: Double) -> Double { min(max(v, lo), hi) }
        let c = clamp(centre)
        return positions(start: clamp(c + toNear * halfWidth), end: clamp(c - toNear * halfWidth), count: count)
    }

    private static func round4(_ v: Double) -> Double { (v * 10_000).rounded(.toNearestOrAwayFromZero) / 10_000 }
}

/// B21 wording for a focus-stacked result, shared with Android through focus_video_logic.json.
public enum FocusSummary {
    /// Number of distinct frames that supplied at least one pixel, from the engine's index map (255 = undetermined).
    public static func framesUsed(_ index: [UInt8], frameCount: Int) -> Int {
        var seen = [Bool](repeating: false, count: max(frameCount, 0))
        for v in index where Int(v) < frameCount { seen[Int(v)] = true }
        return seen.filter { $0 }.count
    }

    public static func message(frames: Int, used: Int, undeterminedFraction: Double, width: Int, height: Int) -> String {
        let percent = Int((undeterminedFraction * 100).rounded(.toNearestOrAwayFromZero))
        let detail = percent > 0 ? " \(percent) % of the image had too little detail in every frame and is taken from the sharpest overall frame." : ""
        return "Focus-stacked \(frames) frames on this device; \(used) contributed sharp detail. Grey working copy, \(width) × \(height) px.\(detail)"
    }
}

/// Bounded microscope video recording (Gate R6-04): no audio, a duration cap and a storage budget.
public enum VideoPolicy {
    public static let maxSeconds = 60
    public static let reserveBytes: Int64 = 500 * 1024 * 1024

    public static func estimatedBytes(bitsPerSecond: Int64, seconds: Int) -> Int64 { bitsPerSecond / 8 * Int64(seconds) }

    /// Longest allowed recording given free storage: capped at maxSeconds, 0 if it cannot start.
    public static func allowedSeconds(bitsPerSecond: Int64, freeBytes: Int64) -> Int {
        guard bitsPerSecond > 0 else { return 0 }
        let usable = freeBytes - reserveBytes
        guard usable > 0 else { return 0 }
        return Int(min(Int64(maxSeconds), usable / (bitsPerSecond / 8)))
    }
}
