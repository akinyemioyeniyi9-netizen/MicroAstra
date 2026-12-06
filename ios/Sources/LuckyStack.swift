import Foundation
import MicroAstraCore

/// Swift binding to B26 lucky imaging in the shared C++ engine (core/src/lucky.cpp): frames are ranked by sharpness,
/// the sharpest share is aligned by whole-pixel translation to the sharpest frame and averaged. Engineering output.
public enum LuckyBridge {
    public static let maxFrames = 32
    public static let minSize = 160
    public static let margin = 52
    /// Share of the burst kept: the sharpest quarter.
    public static let keepPercent = 25

    public struct Result: Equatable {
        public let status: UInt32
        public let width: Int
        public let height: Int
        public let referenceFrame: Int
        public let selectedMask: UInt32
        public let stackedMask: UInt32
        public let referenceNoise: Double
        public let stackNoise: Double
        public let sharpness: [Double]
        /// Frame i matches the reference at (x + dx, y + dy); [0, 0] for frames not stacked.
        public let shifts: [[Int]]
        public let pixels: [UInt8]?
        public var selectedCount: Int { selectedMask.nonzeroBitCount }
        public var stackedCount: Int { stackedMask.nonzeroBitCount }
        public func stacked(_ i: Int) -> Bool { stackedMask & (1 << UInt32(i)) != 0 }
        public var framesUsed: [Int] { sharpness.indices.filter(stacked) }
    }

    public static func stack(_ frames: [[UInt8]], width: Int, height: Int, keepPercent: Int = keepPercent) -> Result {
        let invalid = Result(status: EngineBridge.invalidArgument, width: 0, height: 0, referenceFrame: 0, selectedMask: 0, stackedMask: 0,
                             referenceNoise: 0, stackNoise: 0, sharpness: [], shifts: [], pixels: nil)
        guard (2...maxFrames).contains(frames.count), width >= minSize, height >= minSize, (10...100).contains(keepPercent),
              frames.allSatisfy({ $0.count == width * height }) else { return invalid }
        var output = [UInt8](repeating: 0, count: (width - 2 * margin) * (height - 2 * margin))
        var info = ma_lucky_v1()
        info.struct_size = UInt32(MemoryLayout<ma_lucky_v1>.size)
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
                        ma_lucky_stack_gray8(context, p.baseAddress, UInt32(v.count), UInt32(keepPercent), out.baseAddress, out.count, &info)
                    }
                }
            }
        }
        let sharpness = withUnsafeBytes(of: info.sharpness) { Array($0.bindMemory(to: Double.self)) }
        let dx = withUnsafeBytes(of: info.dx) { Array($0.bindMemory(to: Int32.self)) }
        let dy = withUnsafeBytes(of: info.dy) { Array($0.bindMemory(to: Int32.self)) }
        return Result(status: status, width: Int(info.width), height: Int(info.height), referenceFrame: Int(info.reference_frame),
                      selectedMask: info.selected_mask, stackedMask: info.stacked_mask, referenceNoise: info.reference_noise,
                      stackNoise: info.stack_noise, sharpness: frames.indices.map { sharpness[$0] },
                      shifts: frames.indices.map { [Int(dx[$0]), Int(dy[$0])] }, pixels: status == EngineBridge.ok ? output : nil)
    }
}

/// B26 rules shared with Android through shared/conformance/lucky_logic.json. Gate R9-02: single-frame versus stacked
/// noise is reported for every result, as estimates.
public struct LuckyRecord: Equatable {
    public let keepPercent: Int
    public let referenceFrame: Int
    public let framesUsed: [Int]
    public let noiseReference: Double
    public let noiseStack: Double
    public init(keepPercent: Int, referenceFrame: Int, framesUsed: [Int], noiseReference: Double, noiseStack: Double) {
        self.keepPercent = keepPercent
        self.referenceFrame = referenceFrame
        self.framesUsed = framesUsed
        self.noiseReference = noiseReference
        self.noiseStack = noiseStack
    }

    /// Fixed key order; noise as fixed-point strings so both apps write the same bytes.
    public func json() -> String {
        "{\"keep_percent\":\(keepPercent),\"reference_frame\":\(referenceFrame),"
            + "\"frames_used\":[\(framesUsed.map(String.init).joined(separator: ","))],"
            + "\"noise_reference\":\"\(ScaleMeasurement.fixed(noiseReference, 2))\",\"noise_stack\":\"\(ScaleMeasurement.fixed(noiseStack, 2))\"}"
    }
}

public enum LuckySummary {
    public static func message(status: UInt32, frames: Int, selected: Int, stacked: Int, referenceFrame: Int, noiseReference: Double,
                               noiseStack: Double, width: Int, height: Int) -> String {
        guard status == EngineBridge.ok else {
            return "Fewer than two of the sharpest frames could be aligned (too little detail, or the target moved more than 48 px), so nothing was stacked. The originals are kept as captured."
        }
        let left = selected - stacked
        let leftOut = left > 0 ? " \(left) of the sharpest frames could not be aligned and \(left == 1 ? "was" : "were") left out." : ""
        return "Stacked the sharpest \(stacked) of \(frames) frames on this device, aligned to frame \(referenceFrame + 1). "
            + "Noise estimate \(ScaleMeasurement.fixed(noiseReference, 1)) → \(ScaleMeasurement.fixed(noiseStack, 1)) grey levels. "
            + "Grey working copy, \(width) × \(height) px.\(leftOut)"
    }
}
