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

    private static func round4(_ v: Double) -> Double { (v * 10_000).rounded(.toNearestOrAwayFromZero) / 10_000 }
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
