import Foundation
import MicroAstraCore

/// Swift binding to B23 star alignment, stacking and angular separation in the shared C++ engine
/// (core/src/star_stack.cpp). Frames are aligned by rotation and translation from matched stars and averaged;
/// frames that do not match are left out. No optical, astrometric or limiting-magnitude claim.
public enum StarStackBridge {
    public static let maxFrames = 32
    public static let minSize = 64

    /// Frame i to reference: x' = cos(a) x - sin(a) y + dx, y' = sin(a) x + cos(a) y + dy.
    public struct Transform: Equatable {
        public let angleDeg: Double
        public let dx: Double
        public let dy: Double
        public let matched: Int
        public let residualPx: Double
    }

    public struct Result: Equatable {
        public let status: UInt32
        public let width: Int
        public let height: Int
        public let referenceFrame: Int
        public let alignedMask: UInt32
        public let starsReference: Int
        public let minCoverage: Int
        public let transforms: [Transform]
        public let pixels: [UInt8]?
        public var alignedCount: Int { alignedMask.nonzeroBitCount }
        public func aligned(_ i: Int) -> Bool { alignedMask & (1 << UInt32(i)) != 0 }
    }

    public static func stack(_ frames: [[UInt8]], width: Int, height: Int) -> Result {
        let invalid = Result(status: EngineBridge.invalidArgument, width: 0, height: 0, referenceFrame: 0, alignedMask: 0,
                             starsReference: 0, minCoverage: 0, transforms: [], pixels: nil)
        guard (2...maxFrames).contains(frames.count), width >= minSize, height >= minSize,
              frames.allSatisfy({ $0.count == width * height }) else { return invalid }
        var output = [UInt8](repeating: 0, count: width * height)
        var info = ma_star_stack_v1()
        info.struct_size = UInt32(MemoryLayout<ma_star_stack_v1>.size)
        info.abi_version = ma_abi_version()
        var ctx: OpaquePointer?
        guard ma_context_create(&ctx) == 0, let context = ctx else { return invalid }
        defer { ma_context_destroy(context) }
        let joined = frames.flatMap { $0 }
        let status: UInt32 = joined.withUnsafeBufferPointer { all -> UInt32 in
            let views = frames.indices.map { i -> ma_frame_v1 in
                ma_frame_v1(struct_size: UInt32(MemoryLayout<ma_frame_v1>.size), abi_version: ma_abi_version(),
                            width: UInt32(width), height: UInt32(height), pixel_format: UInt32(MA_FORMAT_GRAY8),
                            colour_space: UInt32(MA_COLOUR_LINEAR_GRAY), row_stride_bytes: width,
                            buffer_size_bytes: width * height, data: all.baseAddress.map { $0 + i * width * height },
                            timestamp_ns: -1 /* MA_TIMESTAMP_UNKNOWN */, calibration_valid: 0)
            }
            return views.withUnsafeBufferPointer { v -> UInt32 in
                var pointers: [UnsafePointer<ma_frame_v1>?] = (0..<v.count).map { v.baseAddress! + $0 }
                return pointers.withUnsafeMutableBufferPointer { p -> UInt32 in
                    output.withUnsafeMutableBufferPointer { out -> UInt32 in
                        ma_star_stack_gray8(context, p.baseAddress, UInt32(v.count), out.baseAddress, out.count, &info)
                    }
                }
            }
        }
        let angle = withUnsafeBytes(of: info.angle_deg) { Array($0.bindMemory(to: Double.self)) }
        let dx = withUnsafeBytes(of: info.dx) { Array($0.bindMemory(to: Double.self)) }
        let dy = withUnsafeBytes(of: info.dy) { Array($0.bindMemory(to: Double.self)) }
        let matched = withUnsafeBytes(of: info.matched) { Array($0.bindMemory(to: UInt32.self)) }
        let residual = withUnsafeBytes(of: info.residual_px) { Array($0.bindMemory(to: Double.self)) }
        return Result(status: status, width: Int(info.width), height: Int(info.height), referenceFrame: Int(info.reference_frame),
                      alignedMask: info.aligned_mask, starsReference: Int(info.stars_reference), minCoverage: Int(info.min_coverage),
                      transforms: frames.indices.map { Transform(angleDeg: angle[$0], dx: dx[$0], dy: dy[$0], matched: Int(matched[$0]),
                                                                 residualPx: residual[$0]) },
                      pixels: status == EngineBridge.ok ? output : nil)
    }

    public struct Angle: Equatable {
        public let status: UInt32
        public let degrees: Double
        public let uncertaintyDegrees: Double
    }

    public static func angle(_ k: Intrinsics.Pinhole, x0: Double, y0: Double, x1: Double, y1: Double, pointUPx: Double) -> Angle {
        var intrinsics = ma_intrinsics_v1()
        intrinsics.struct_size = UInt32(MemoryLayout<ma_intrinsics_v1>.size)
        intrinsics.abi_version = ma_abi_version()
        intrinsics.fx = k.fx
        intrinsics.fy = k.fy
        intrinsics.cx = k.cx
        intrinsics.cy = k.cy
        intrinsics.focal_u_rel = k.focalURel
        var out = ma_angle_v1()
        out.struct_size = UInt32(MemoryLayout<ma_angle_v1>.size)
        out.abi_version = ma_abi_version()
        let status = ma_angular_separation(&intrinsics, x0, y0, x1, y1, pointUPx, &out)
        return Angle(status: status, degrees: out.angle_deg, uncertaintyDegrees: out.angle_u_deg)
    }
}

/// B23 rules shared with Android through shared/conformance/star_logic.json: pinhole intrinsics from the field of
/// view, angle wording, and star-stack result wording. Gate R9-05: these intrinsics come from what the platform reports
/// (AVFoundation field of view, or Camera2 focal length and sensor size), assume the image spans the sensor's long side
/// and no distortion, carry an assumed 3 % focal uncertainty, and stay labelled unvalidated until a device check.
public enum Intrinsics {
    public static let assumedFocalURel = 0.03

    public struct Pinhole: Equatable {
        public let fx: Double
        public let fy: Double
        public let cx: Double
        public let cy: Double
        public let focalURel: Double
    }

    /// Field of view across the sensor's long side, degrees, from a focal length and physical sensor size.
    public static func fieldOfViewDeg(focalMm: Double, sensorLongMm: Double) -> Double? {
        guard focalMm > 0, sensorLongMm > 0, focalMm.isFinite, sensorLongMm.isFinite else { return nil }
        return 2 * atan(sensorLongMm / (2 * focalMm)) * 180 / .pi
    }

    /// Pinhole for a `width` x `height` image whose long side spans `fovLongDeg` at zoom 1, digitally zoomed by `zoom`.
    public static func fromFieldOfView(_ fovLongDeg: Double, width: Int, height: Int, zoom: Double) -> Pinhole? {
        guard fovLongDeg > 0, fovLongDeg < 180, width > 0, height > 0, zoom >= 1, zoom.isFinite else { return nil }
        let f = Double(max(width, height)) / 2 / tan(fovLongDeg * .pi / 360) * zoom
        return Pinhole(fx: f, fy: f, cx: Double(width - 1) / 2, cy: Double(height - 1) / 2, focalURel: assumedFocalURel)
    }

    /// Angle with expanded uncertainty (k = 2): degrees from 1°, arcminutes from 1′, otherwise arcseconds.
    public static func formatAngle(degrees: Double, standardUncertaintyDeg: Double) -> String {
        let (scale, unit): (Double, String) = degrees >= 1 ? (1, "°") : degrees * 60 >= 1 ? (60, "′") : (3600, "″")
        let value = degrees * scale
        let expanded = 2 * standardUncertaintyDeg * scale
        guard expanded > 0 else { return "\(ScaleMeasurement.fixed(value, 2))\(unit)" }
        let decimals = min(6, max(0, 1 - Int(log10(expanded).rounded(.down))))
        return "\(ScaleMeasurement.fixed(value, decimals)) ± \(ScaleMeasurement.fixed(expanded, decimals))\(unit) (k=2)"
    }
}

public enum StarSummary {
    public static func message(status: UInt32, frames: Int, aligned: Int, starsReference: Int, width: Int, height: Int) -> String {
        guard status == EngineBridge.ok else {
            return "Fewer than two frames showed enough matching stars, so nothing was stacked. The originals are kept as captured."
        }
        let left = frames - aligned
        let leftOut = left > 0 ? " \(left) \(left == 1 ? "frame" : "frames") did not match the reference and \(left == 1 ? "was" : "were") left out." : ""
        return "Star-stacked \(aligned) of \(frames) frames on this device (\(starsReference) stars in the reference frame). Grey working copy, \(width) × \(height) px.\(leftOut)"
    }
}
