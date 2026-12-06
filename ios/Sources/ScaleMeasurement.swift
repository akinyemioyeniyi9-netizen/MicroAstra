import Foundation
import MicroAstraCore

/// Swift binding to the B20 measurement functions of the shared C++ engine
/// (core/src/measurement.cpp). Thin: argument shaping and result types only.
/// Synthetic-tested; physical measurement acceptance needs device evidence (Gate R7-03).
public enum MeasurementBridge {
    /// Engine result of imaging a known-pitch target. Standard uncertainties (k = 1).
    public struct Scale: Equatable {
        public let status: UInt32
        public let periodPx: Double
        public let periodUPx: Double
        public let umPerPx: Double
        public let umPerPxU: Double
        public let correlation: Double
        public let angleCorrectionDeg: Double
        public let residualRmsPx: Double
        public let graduations: Int
    }

    public struct Length: Equatable {
        public let status: UInt32
        public let lengthPx: Double
        public let lengthUm: Double
        public let lengthUUm: Double
    }

    public struct ScaleBar: Equatable {
        public let status: UInt32
        public let lengthUm: Double
        public let lengthPx: Double
    }

    public static func calibrate(pixels: [UInt8], width: Int, height: Int, segment: [Double], pitchUm: Double,
                                 pitchUUm: Double, band: Int = 4) -> Scale {
        var out = ma_scale_calibration_v1()
        out.struct_size = UInt32(MemoryLayout<ma_scale_calibration_v1>.size)
        out.abi_version = ma_abi_version()
        var status = EngineBridge.invalidArgument
        if width > 0, height > 0, pixels.count == width * height, segment.count == 4, band >= 0 {
            var request = ma_scale_request_v1()
            request.struct_size = UInt32(MemoryLayout<ma_scale_request_v1>.size)
            request.abi_version = ma_abi_version()
            request.x0 = segment[0]
            request.y0 = segment[1]
            request.x1 = segment[2]
            request.y1 = segment[3]
            request.band_half_width = UInt32(band)
            request.pitch_um = pitchUm
            request.pitch_u_um = pitchUUm
            var ctx: OpaquePointer?
            if ma_context_create(&ctx) == 0, let context = ctx {
                defer { ma_context_destroy(context) }
                status = pixels.withUnsafeBufferPointer { buffer -> UInt32 in
                    var frame = ma_frame_v1(struct_size: UInt32(MemoryLayout<ma_frame_v1>.size),
                                            abi_version: ma_abi_version(), width: UInt32(width), height: UInt32(height),
                                            pixel_format: UInt32(MA_FORMAT_GRAY8),
                                            colour_space: UInt32(MA_COLOUR_LINEAR_GRAY), row_stride_bytes: width,
                                            buffer_size_bytes: width * height, data: buffer.baseAddress,
                                            timestamp_ns: -1 /* MA_TIMESTAMP_UNKNOWN */, calibration_valid: 0)
                    return ma_calibrate_scale_gray8(context, &frame, &request, &out)
                }
            }
        }
        return Scale(status: status, periodPx: out.period_px, periodUPx: out.period_u_px, umPerPx: out.um_per_px,
                     umPerPxU: out.um_per_px_u, correlation: out.correlation,
                     angleCorrectionDeg: out.angle_correction_deg, residualRmsPx: out.residual_rms_px,
                     graduations: Int(out.graduations))
    }

    public static func measure(umPerPx: Double, umPerPxU: Double, x0: Double, y0: Double, x1: Double, y1: Double,
                               pointUPx: Double) -> Length {
        var calibration = ma_scale_calibration_v1()
        calibration.struct_size = UInt32(MemoryLayout<ma_scale_calibration_v1>.size)
        calibration.abi_version = ma_abi_version()
        calibration.um_per_px = umPerPx
        calibration.um_per_px_u = umPerPxU
        var out = ma_length_v1()
        out.struct_size = UInt32(MemoryLayout<ma_length_v1>.size)
        out.abi_version = ma_abi_version()
        let status = ma_measure_length(&calibration, x0, y0, x1, y1, pointUPx, &out)
        return Length(status: status, lengthPx: out.length_px, lengthUm: out.length_um, lengthUUm: out.length_u_um)
    }

    public static func scaleBar(umPerPx: Double, imageWidth: Int, fraction: Double = 0.25) -> ScaleBar {
        var out = ma_scale_bar_v1()
        out.struct_size = UInt32(MemoryLayout<ma_scale_bar_v1>.size)
        out.abi_version = ma_abi_version()
        let status = imageWidth > 0 ? ma_scale_bar(umPerPx, UInt32(imageWidth), fraction, &out) : EngineBridge.invalidArgument
        return ScaleBar(status: status, lengthUm: out.length_um, lengthPx: out.length_px)
    }
}

/// B20 rules that decide whether a stored scale calibration may be applied to an image, and how
/// calibrated lengths and scale bars are written. Pure logic, shared with Android through
/// shared/conformance/measurement_logic.json.
///
/// A calibration measured from a known-pitch target applies only to images taken with the same
/// camera, zoom, focus distance and resolution (Mandate s5). When any of these differs or the
/// focus distance was not reported, no scale or measurement is shown.
public enum ScaleMeasurement {
    public static let zoomRelativeTolerance = 0.005
    public static let focusAbsoluteToleranceDiopters = 0.05
    public static let focusRelativeTolerance = 0.02

    /// Optical geometry an image was captured with. focusDiopters is nil when the camera did not report it.
    public struct Geometry: Codable, Equatable {
        public let cameraId: String
        public let zoomRatio: Double
        public let focusDiopters: Double?
        public let width: Int
        public let height: Int
        public init(cameraId: String, zoomRatio: Double, focusDiopters: Double?, width: Int, height: Int) {
            self.cameraId = cameraId; self.zoomRatio = zoomRatio; self.focusDiopters = focusDiopters
            self.width = width; self.height = height
        }
    }

    public struct Calibration: Codable, Equatable {
        public let geometry: Geometry
        public let umPerPx: Double
        public let umPerPxU: Double
        public let targetPitchUm: Double
        public let graduations: Int
        public let createdEpochMs: Int64
        public init(geometry: Geometry, umPerPx: Double, umPerPxU: Double, targetPitchUm: Double, graduations: Int,
                    createdEpochMs: Int64) {
            self.geometry = geometry; self.umPerPx = umPerPx; self.umPerPxU = umPerPxU
            self.targetPitchUm = targetPitchUm; self.graduations = graduations; self.createdEpochMs = createdEpochMs
        }
    }

    public enum Applicability: String, CaseIterable {
        case applies, differentCamera = "different_camera", differentZoom = "different_zoom"
        case focusNotReported = "focus_not_reported", differentFocus = "different_focus"
        case differentResolution = "different_resolution"

        public var message: String {
            switch self {
            case .applies: return "Calibrated at this camera, zoom, focus and resolution."
            case .differentCamera: return "Calibrated with a different camera lens."
            case .differentZoom: return "Calibrated at a different zoom."
            case .focusNotReported: return "This camera did not report its focus distance, so the scale cannot be confirmed."
            case .differentFocus: return "Focus has changed since calibration."
            case .differentResolution: return "Calibrated at a different image size."
            }
        }
    }

    public static func applicability(_ calibration: Calibration, image: Geometry) -> Applicability {
        let c = calibration.geometry
        if c.cameraId != image.cameraId { return .differentCamera }
        if abs(c.zoomRatio - image.zoomRatio) > zoomRelativeTolerance * c.zoomRatio { return .differentZoom }
        guard let cf = c.focusDiopters, let f = image.focusDiopters else { return .focusNotReported }
        if abs(cf - f) > max(focusAbsoluteToleranceDiopters, focusRelativeTolerance * abs(cf)) { return .differentFocus }
        if c.width != image.width || c.height != image.height { return .differentResolution }
        return .applies
    }

    /// Focus distance of a burst for calibration purposes: the median of the per-frame values when every frame
    /// reported one and they agree within the focus tolerance; otherwise nil (focus not confirmed).
    public static func burstFocus(_ values: [Double?]) -> Double? {
        guard !values.isEmpty, values.allSatisfy({ $0 != nil && $0!.isFinite }) else { return nil }
        let sorted = values.map { $0! }.sorted()
        let n = sorted.count
        let median = n % 2 == 1 ? sorted[n / 2] : (sorted[n / 2 - 1] + sorted[n / 2]) / 2
        let tolerance = max(focusAbsoluteToleranceDiopters, focusRelativeTolerance * abs(median))
        return sorted.last! - sorted.first! <= tolerance ? median : nil
    }

    /// Rounds half away from zero to `decimals` places and prints with exactly that many digits.
    public static func fixed(_ value: Double, _ decimals: Int) -> String {
        let f = pow(10.0, Double(decimals))
        let rounded = (abs(value) * f + 0.5).rounded(.down) / f
        return String(format: "%.\(decimals)f", locale: Locale(identifier: "en_US_POSIX"), value < 0 ? -rounded : rounded)
    }

    /// Length with expanded uncertainty (k = 2), uncertainty to two significant figures and the
    /// value to the same decimal place. Micrometres below 1000 um, millimetres from 1000 um.
    public static func formatLength(um lengthUm: Double, standardUncertaintyUm: Double) -> String {
        let mm = lengthUm >= 1000
        let divisor = mm ? 1000.0 : 1.0
        let unit = mm ? "mm" : "µm"
        let value = lengthUm / divisor
        let expanded = 2 * standardUncertaintyUm / divisor
        if expanded <= 0 { return "\(fixed(value, mm ? 3 : 1)) \(unit)" }
        let decimals = min(6, max(0, 1 - Int(log10(expanded).rounded(.down))))
        return "\(fixed(value, decimals)) ± \(fixed(expanded, decimals)) \(unit) (k=2)"
    }

    /// Scale bar label: whole 1/2/5 x 10^k values in um below 1000 um, otherwise mm.
    public static func formatBar(um lengthUm: Double) -> String {
        let mm = lengthUm >= 1000
        var text = fixed(mm ? lengthUm / 1000 : lengthUm, 3)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return "\(text) \(mm ? "mm" : "µm")"
    }
}

/// B20: optical geometry a burst was captured with, as the camera reported it. `focus` has one entry per frame (nil when
/// that frame did not report it) in `focusUnit`: "lens_position_percent" on iOS (AVFoundation lensPosition x 100,
/// 0 = nearest, 100 = farthest), because AVFoundation reports no focus distance; "diopters" on Android. Calibrations bind by camera
/// id, so the two units are never compared. Provenance records integer fixed-point values (zoom x1000, focus x10000,
/// rounded half away from zero) so both apps write the same JSON. Mirrors CaptureGeometry in ScaleMeasurement.kt.
public struct CaptureGeometry: Equatable {
    public static let diopters = "diopters"
    public static let lensPositionPercent = "lens_position_percent"

    public let cameraId: String
    public let zoom: Float
    public let focus: [Float?]
    public let nearestFocus: Float
    public let focusUnit: String
    /// B23: field of view across the image's long side at zoom 1, degrees, as the platform reports it; nil if unknown.
    public let fieldOfViewDeg: Double?

    public init(cameraId: String, zoom: Float, focus: [Float?], nearestFocus: Float, focusUnit: String = CaptureGeometry.lensPositionPercent,
                fieldOfViewDeg: Double? = nil) {
        self.cameraId = cameraId; self.zoom = zoom; self.focus = focus; self.nearestFocus = nearestFocus; self.focusUnit = focusUnit
        self.fieldOfViewDeg = fieldOfViewDeg
    }

    /// B23: pinhole intrinsics for an analysis image of `width` x `height` from this burst; nil without a field of view.
    public func intrinsics(width: Int, height: Int) -> Intrinsics.Pinhole? {
        fieldOfViewDeg.flatMap { Intrinsics.fromFieldOfView($0, width: width, height: height, zoom: Double(zoom)) }
    }

    /// Focus of the whole burst for calibration binding (see ScaleMeasurement.burstFocus).
    public var burstFocus: Double? { ScaleMeasurement.burstFocus(focus.map { $0.map(Double.init) }) }

    /// Geometry of an analysis image of `width` x `height` derived from this burst.
    public func at(width: Int, height: Int) -> ScaleMeasurement.Geometry {
        ScaleMeasurement.Geometry(cameraId: cameraId, zoomRatio: Double(zoom), focusDiopters: burstFocus, width: width, height: height)
    }

    public func json() -> String {
        func fx(_ v: Double, _ scale: Double) -> Int64 {
            let m = Int64((abs(v) * scale + 0.5).rounded(.down))
            return v < 0 ? -m : m
        }
        func safe(_ s: String) -> String {
            String(s.unicodeScalars.filter { u in
                (u >= "a" && u <= "z") || (u >= "A" && u <= "Z") || (u >= "0" && u <= "9") || u == "-" || u == "_" || u == "."
            }.map(Character.init))
        }
        let values = "[" + focus.map { $0.map { String(fx(Double($0), 10_000)) } ?? "null" }.joined(separator: ",") + "]"
        let burst = burstFocus.map { String(fx($0, 10_000)) } ?? "null"
        return "{\"camera_id\":\"\(safe(cameraId))\",\"zoom_x1000\":\(fx(Double(zoom), 1000)),\"focus_unit\":\"\(safe(focusUnit))\","
            + "\"focus_x10000\":\(values),\"burst_focus_x10000\":\(burst),\"nearest_focus_x10000\":\(fx(Double(nearestFocus), 10_000))"
            + (fieldOfViewDeg.map { ",\"field_of_view_deg_x10000\":\(fx($0, 10_000))" } ?? "") + "}"
    }
}

/// Local store of scale calibrations (app-private storage, never uploaded). One JSON file; the
/// user can delete any calibration. Writes are atomic.
public struct CalibrationStore {
    public let file: URL
    public init(file: URL) { self.file = file }

    public func load() -> [ScaleMeasurement.Calibration] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([ScaleMeasurement.Calibration].self, from: data)) ?? []
    }

    public func save(_ all: [ScaleMeasurement.Calibration]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(all).write(to: file, options: [.atomic])
    }

    /// Adds a calibration, replacing any earlier one for exactly the same geometry.
    public func add(_ c: ScaleMeasurement.Calibration) throws { try save(load().filter { $0.geometry != c.geometry } + [c]) }

    public func delete(_ c: ScaleMeasurement.Calibration) throws { try save(load().filter { $0 != c }) }

    /// Most recent calibration that applies to the image geometry, if any.
    public func applicable(to image: ScaleMeasurement.Geometry) -> ScaleMeasurement.Calibration? {
        load().filter { ScaleMeasurement.applicability($0, image: image) == .applies }.max { $0.createdEpochMs < $1.createdEpochMs }
    }
}
