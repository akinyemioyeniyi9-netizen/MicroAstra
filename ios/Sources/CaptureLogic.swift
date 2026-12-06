import CryptoKit
import Foundation

// Pure capture-path logic, matching android/.../CaptureLogic.kt and checked by both apps against
// shared/conformance/app_logic.json. No camera or UI APIs, so every rule runs in `swift test`.

/// Single photo; a burst aligned and stacked by the shared C++ engine (at most EngineBridge.maxFrames); or (B21,
/// Microscope only) a focus sweep merged by focus stacking.
public enum CaptureMode: String, CaseIterable {
    /// `video` (B24) is microscope video; no frames go to the engine.
    /// `lucky` (B26) is lucky imaging of a planet or the Moon.
    case single, stack, focus, stars, video, lucky
    public var frames: Int { self == .single ? 1 : self == .stars ? 16 : self == .lucky ? 24 : self == .video ? 0 : 8 }
    public var key: String { rawValue }
    public var label: String {
        switch self {
        case .single: return "Single"
        case .stack: return "Stack"
        case .focus: return "Focus"
        case .stars: return "Stars"
        case .video: return "Video"
        case .lucky: return "Planet"
        }
    }

    /// One line for the mode screen.
    public var detail: String {
        switch self {
        case .single: return "One standard photo"
        case .stack: return "\(frames) frames, aligned and stacked on device"
        case .focus: return "\(frames) frames across a short focus sweep, merged for depth of field"
        case .stars: return "\(frames) frames aligned on the stars (turn and shift) and stacked on device"
        case .video: return "Up to \(VideoPolicy.maxSeconds) s of video, no audio, kept as recorded"
        case .lucky: return "\(frames) frames; the sharpest \(LuckyBridge.keepPercent) % aligned and stacked on device"
        }
    }

    /// Engine operation recorded in provenance.
    public var operation: String {
        switch self {
        case .focus: return "ma_focus_stack_gray8"
        case .stars: return "ma_star_stack_gray8"
        case .lucky: return "ma_lucky_stack_gray8"
        case .video: return "none"
        default: return "ma_burst_stack_gray8"
        }
    }

    /// Modes offered for `instrument`: focus stacking and video are for close subjects only.
    public static func available(_ instrument: Instrument) -> [CaptureMode] { instrument == .microscope ? [.single, .stack, .focus, .video] : [.single, .stack, .lucky, .stars] }
}

/// A rear camera as the platform reports it. `closestFocusMetres` is nil when the lens reports no focus range.
public struct LensInfo: Equatable {
    public let id: String
    public let focalLengthMm: Float
    public let closestFocusMetres: Float?
    public init(id: String, focalLengthMm: Float, closestFocusMetres: Float?) {
        self.id = id
        self.focalLengthMm = focalLengthMm
        self.closestFocusMetres = closestFocusMetres
    }
}

public enum LensChoice {
    /// Microscope: the lens that focuses closest (ties: shorter focal length, then id).
    /// Telescope: the longest focal length (ties: closer focus, then id). Nil when there is no rear lens.
    public static func choose(_ instrument: Instrument, _ lenses: [LensInfo]) -> LensInfo? {
        func focus(_ l: LensInfo) -> Float { l.closestFocusMetres ?? .infinity }
        switch instrument {
        case .microscope:
            return lenses.min { a, b in
                (focus(a), a.focalLengthMm, a.id) < (focus(b), b.focalLengthMm, b.id)
            }
        case .telescope:
            return lenses.min { a, b in
                (-a.focalLengthMm, focus(a), a.id) < (-b.focalLengthMm, focus(b), b.id)
            }
        }
    }

    /// Camera2 reports the minimum focus distance in diopters; 0 means fixed focus.
    public static func closestFocus(diopters: Float?) -> Float? {
        guard let d = diopters, d > 0 else { return nil }
        return 1 / d
    }

    /// AVFoundation reports minimumFocusDistance in millimetres; negative means unknown.
    public static func closestFocus(millimetres: Float?) -> Float? {
        guard let mm = millimetres, mm > 0 else { return nil }
        return mm / 1000
    }

    public static func describe(_ lens: LensInfo) -> String { String(format: "Rear lens %.1f mm", locale: Locale(identifier: "en_US_POSIX"), lens.focalLengthMm) }
}

/// Grey working copy for the engine: integer BT.601 luma, longest side at most `maxSide`.
public enum Gray8 {
    public static let maxSide = 1024

    public static func luma(_ r: Int, _ g: Int, _ b: Int) -> Int { (77 * r + 150 * g + 29 * b + 128) >> 8 }

    /// RGBA8 bytes (alpha ignored) to grey.
    public static func fromRGBA(_ rgba: [UInt8]) -> [UInt8] {
        let count = rgba.count / 4
        var out = [UInt8](repeating: 0, count: count)
        for i in 0..<count {
            out[i] = UInt8(luma(Int(rgba[4 * i]), Int(rgba[4 * i + 1]), Int(rgba[4 * i + 2])))
        }
        return out
    }

    /// Working size for a `width` x `height` image, or nil when it is too small for burst stacking.
    public static func workingSize(_ width: Int, _ height: Int, maxSide: Int = maxSide) -> (Int, Int)? {
        guard width > 0, height > 0 else { return nil }
        let longest = max(width, height)
        var w = width, h = height
        if longest > maxSide {
            let scale = Double(maxSide) / Double(longest)
            w = max(1, Int((Double(width) * scale + 0.5).rounded(.down)))
            h = max(1, Int((Double(height) * scale + 0.5).rounded(.down)))
        }
        return w < EngineBridge.burstMinSize || h < EngineBridge.burstMinSize ? nil : (w, h)
    }
}

/// When a live camera may start. The Telescope always needs the Sun safety confirmation for this session.
public enum CameraStartGate {
    public static func canStart(_ instrument: Instrument, sunConfirmed: Bool, buildEnabled: Bool, permissionGranted: Bool, foreground: Bool) -> Bool {
        buildEnabled && permissionGranted && foreground && (instrument == .microscope || sunConfirmed)
    }

    /// The Sun safety sheet is shown before every Telescope camera session and never for the Microscope.
    public static func needsSunCheck(_ instrument: Instrument) -> Bool { instrument == .telescope }
}

public enum StackSummary {
    public static func largestShift(_ shifts: [[Int]]) -> Double {
        shifts.map { hypot(Double($0[0]), Double($0[1])) }.max() ?? 0
    }

    public static func formatShift(_ px: Double) -> String { String(format: "%.1f px", locale: Locale(identifier: "en_US_POSIX"), px) }

    public static func statusName(_ status: UInt32) -> String {
        switch status {
        case 0: return "OK"
        case 1: return "INVALID_ARGUMENT"
        case 2: return "UNSUPPORTED"
        case 4: return "BUFFER_TOO_SMALL"
        case 5: return "CANCELLED"
        case 6: return "OUT_OF_MEMORY"
        case 7: return "AMBIGUOUS"
        default: return "ERROR_\(status)"
        }
    }
}

public func sha256Hex(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

/// Inputs for the provenance record saved next to every result.
public struct ProvenanceInput {
    public var instrument: Instrument
    public var createdMillis: Int64
    public var platform: String
    public var mode: CaptureMode
    public var lens: String
    public var framesRequested: Int
    public var originals: [(bytes: Int, sha256: String)]
    public var engineAbi: Int?
    public var engineStatus: String?
    public var workingWidth: Int?
    public var workingHeight: Int?
    public var shifts: [[Int]]?
    public var failedFrame: Int?
    public var resultWidth: Int?
    public var resultHeight: Int?
    /// B20: optical geometry of the burst; nil when the camera did not report it (and for synthetic previews).
    public var geometry: CaptureGeometry?
    /// B26: which frames the lucky stack used; nil for other modes.
    public var lucky: LuckyRecord?

    public init(instrument: Instrument, createdMillis: Int64, platform: String, mode: CaptureMode, lens: String,
                framesRequested: Int, originals: [(bytes: Int, sha256: String)], engineAbi: Int?, engineStatus: String?,
                workingWidth: Int?, workingHeight: Int?, shifts: [[Int]]?, failedFrame: Int?, resultWidth: Int?, resultHeight: Int?,
                geometry: CaptureGeometry? = nil, lucky: LuckyRecord? = nil) {
        self.instrument = instrument
        self.createdMillis = createdMillis
        self.platform = platform
        self.mode = mode
        self.lens = lens
        self.framesRequested = framesRequested
        self.originals = originals
        self.engineAbi = engineAbi
        self.engineStatus = engineStatus
        self.workingWidth = workingWidth
        self.workingHeight = workingHeight
        self.shifts = shifts
        self.failedFrame = failedFrame
        self.resultWidth = resultWidth
        self.resultHeight = resultHeight
        self.geometry = geometry
        self.lucky = lucky
    }
}

/// Deterministic JSON (fixed key order, integers and strings only) so Android and iOS write identical records.
public enum Provenance {
    public static let format = "microastra.result.v1"
    public static let limitations = "Translation-only alignment and mean stacking of a reduced grey working copy on this device. "
        + "Engineering output, not a measurement, calibration or resolution claim. Originals are unmodified."
    public static let focusLimitations = "Focus stack of a reduced grey working copy on this device: each pixel is taken from the frame "
        + "that is sharpest there after translation-only alignment. Frames differ in focus and magnification, so no scale applies. "
        + "Engineering output, not a measurement or depth claim. Originals are unmodified."

    public static let starLimitations = "Star stack of a reduced grey working copy on this device: frames aligned by rotation and translation "
        + "from matched stars (no lens-distortion or field-rotation-centre model) and averaged; frames that did not match were left out. "
        + "shifts_px lists rounded translations only. Engineering output, not an astrometric, photometric or limiting-magnitude claim. "
        + "Originals are unmodified."

    public static let luckyLimitations = "Lucky stack of a reduced grey working copy on this device: frames ranked by a sharpness score, "
        + "the sharpest share aligned by whole-pixel translation to the sharpest frame and averaged; the rest were left out. "
        + "A phone burst is far slower than a planetary video camera, so this picks steadier moments rather than freezing the air. "
        + "No de-rotation, sub-pixel alignment or deconvolution. Noise values are estimates that include fine detail. "
        + "Engineering output, not a measurement. Originals are unmodified."

    public static func limitationsText(_ mode: CaptureMode) -> String {
        mode == .focus ? focusLimitations : mode == .stars ? starLimitations : mode == .lucky ? luckyLimitations : limitations
    }

    static func str(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            default:
                if u.value < 0x20 { out += String(format: "\\u%04x", u.value) } else { out.unicodeScalars.append(u) }
            }
        }
        return out + "\""
    }

    private static func num(_ v: Int?) -> String { v.map(String.init) ?? "null" }

    public static func originalName(_ index: Int) -> String { "frame_\(index).jpg" }

    public static func json(_ p: ProvenanceInput) -> String {
        let originals = p.originals.enumerated().map { i, o in
            "{\"file\":\(str(originalName(i))),\"bytes\":\(o.bytes),\"sha256\":\(str(o.sha256))}"
        }.joined(separator: ",")
        let engine: String
        if let status = p.engineStatus {
            engine = "{\"abi\":\(num(p.engineAbi)),\"operation\":\(str(p.mode.operation)),\"status\":\(str(status)),"
                + "\"working_width\":\(num(p.workingWidth)),\"working_height\":\(num(p.workingHeight))}"
        } else {
            engine = "null"
        }
        let shifts = p.shifts.map { "[" + $0.map { "[\($0[0]),\($0[1])]" }.joined(separator: ",") + "]" } ?? "null"
        let result: String
        if let w = p.resultWidth, let h = p.resultHeight {
            result = "{\"file\":\"result.png\",\"width\":\(w),\"height\":\(h),\"pixel_format\":\"GRAY8\"}"
        } else {
            result = "null"
        }
        return "{\"format\":\(str(format)),\"instrument\":\(str(p.instrument.rawValue)),\"created_ms\":\(p.createdMillis),"
            + "\"platform\":\(str(p.platform)),\"capture_mode\":\(str(p.mode.key)),\"lens\":\(str(p.lens)),"
            + "\"frames_requested\":\(p.framesRequested),\"frames_captured\":\(p.originals.count),\"engine\":\(engine),"
            + "\"shifts_px\":\(shifts),\"failed_frame\":\(num(p.failedFrame)),\"result\":\(result),"
            + "\"originals\":[\(originals)],\"limitations\":\(str(limitationsText(p.mode)))"
            + (p.geometry.map { ",\"geometry\":\($0.json())" } ?? "") + (p.lucky.map { ",\"lucky\":\($0.json())" } ?? "") + "}"
    }
}
