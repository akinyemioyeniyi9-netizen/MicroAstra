import Foundation

/// B24 microscope video, shared with Android through shared/conformance/video_logic.json (Gate R6-04: no audio,
/// bounded duration, storage reserve). The recording is the platform encoder's output, kept as recorded: no frame is
/// analysed, enhanced or measured.
public enum VideoPlan {
    public static let frameRate = 30
    public static let minBitsPerSecond: Int64 = 2_000_000
    public static let maxBitsPerSecond: Int64 = 20_000_000
    /// Shortest recording worth starting; below this the storage reserve refuses the recording.
    public static let minSeconds = 5

    /// Target encoder bit rate: 0.1 bit per pixel per frame, clamped to 2–20 Mbit/s. 0 for an invalid size.
    public static func bitsPerSecond(width: Int, height: Int, frameRate: Int) -> Int64 {
        guard width > 0, height > 0, frameRate > 0 else { return 0 }
        return min(max(Int64(width) * Int64(height) * Int64(frameRate) / 10, minBitsPerSecond), maxBitsPerSecond)
    }

    /// Largest size (by pixels, then width) that fits 1920 × 1080 in either orientation; nil when none does.
    public static func choose(_ sizes: [(Int, Int)]) -> (Int, Int)? {
        sizes.filter { $0.0 > 0 && $0.1 > 0 && max($0.0, $0.1) <= 1920 && min($0.0, $0.1) <= 1080 }
            .max { (Int64($0.0) * Int64($0.1), $0.0) < (Int64($1.0) * Int64($1.1), $1.0) }
    }

    /// Whether a recording can start: at least `minSeconds` fit in storage above the reserve.
    public static func canStart(allowedSeconds: Int) -> Bool { allowedSeconds >= minSeconds }
}

/// Why a recording ended; the raw value is written to provenance.
public enum VideoStop: String {
    case user, timeLimit = "time_limit", storage, interrupted
}

public enum VideoSummary {
    public static let format = "microastra.video.v1"
    public static let limitations = "Video as recorded by this device's encoder (H.264, lossy compression), with no audio track. "
        + "No frame is analysed, enhanced, stacked or measured, and zoom above 1x is a digital crop. Not a measurement or a diagnosis."

    /// m:ss, rounded down to whole seconds.
    public static func clock(_ millis: Int64) -> String {
        let s = Int(max(millis, 0) / 1000)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// Megabytes (10^6 bytes) with one decimal.
    public static func megabytes(_ bytes: Int64) -> String { String(format: "%.1f MB", locale: Locale(identifier: "en_US_POSIX"), Double(max(bytes, 0)) / 1_000_000) }

    public static func stopText(_ stop: VideoStop, allowedSeconds: Int) -> String {
        switch stop {
        case .user: return "Stopped by you."
        case .timeLimit: return "Stopped at the \(allowedSeconds) s limit."
        case .storage: return "Stopped to keep 500 MB free on this device."
        case .interrupted: return "Recording was interrupted; the part recorded before that is kept."
        }
    }

    public static func message(durationMillis: Int64, bytes: Int64, width: Int, height: Int, stop: VideoStop, allowedSeconds: Int) -> String {
        "Recorded \(clock(durationMillis)) of video, \(width) × \(height) px, \(megabytes(bytes)), no audio. \(stopText(stop, allowedSeconds: allowedSeconds))"
    }

    /// provenance.json for a saved recording. Values come from the saved file (duration, size) and the encoder settings.
    public static func provenance(instrument: Instrument, createdMillis: Int64, platform: String, lens: String, fileName: String, durationMillis: Int64,
                                  bytes: Int64, width: Int, height: Int, bitsPerSecond: Int64, allowedSeconds: Int, stop: VideoStop) -> String {
        let s = Provenance.str
        return "{\"format\":\(s(format)),\"instrument\":\(s(instrument.rawValue)),\"created_ms\":\(createdMillis),"
            + "\"platform\":\(s(platform)),\"capture_mode\":\"video\",\"lens\":\(s(lens)),\"file\":\(s(fileName)),"
            + "\"duration_ms\":\(durationMillis),\"bytes\":\(bytes),\"width\":\(width),\"height\":\(height),"
            + "\"frame_rate_target\":\(VideoPlan.frameRate),\"bits_per_second_budget\":\(bitsPerSecond),\"audio\":false,"
            + "\"max_seconds\":\(VideoPolicy.maxSeconds),\"allowed_seconds\":\(allowedSeconds),\"stopped_by\":\(s(stop.rawValue)),"
            + "\"processing\":\"none\",\"limitations\":\(s(limitations))}"
    }
}
