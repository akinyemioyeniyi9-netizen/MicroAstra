import MicroAstraCore

/// Swift binding to B21 focus stacking in the shared C++ engine (core/src/focus_stack.cpp).
/// Each output pixel is a captured value from the frame that is sharpest there; nothing is
/// synthesised. The index map is a relative focus order, not a calibrated depth.
public enum FocusStackBridge {
    public static let maxFrames = 16
    public static let border = 20
    public static let minSize = 96
    public static let undetermined: UInt8 = 255

    public struct Result: Equatable {
        public let status: UInt32
        public let width: Int
        public let height: Int
        public let referenceFrame: Int
        public let unalignedMask: Int
        public let undeterminedPixels: Int
        public let shifts: [[Int]]
        public let pixels: [UInt8]?
        public let index: [UInt8]?
        public var undeterminedFraction: Double { width * height == 0 ? 0 : Double(undeterminedPixels) / Double(width * height) }
    }

    public static func stack(_ frames: [[UInt8]], width: Int, height: Int) -> Result {
        let invalid = Result(status: EngineBridge.invalidArgument, width: 0, height: 0, referenceFrame: 0, unalignedMask: 0,
                             undeterminedPixels: 0, shifts: [], pixels: nil, index: nil)
        guard (2...maxFrames).contains(frames.count), width >= minSize, height >= minSize,
              frames.allSatisfy({ $0.count == width * height }) else { return invalid }
        let size = (width - 2 * border) * (height - 2 * border)
        var output = [UInt8](repeating: 0, count: size)
        var index = [UInt8](repeating: 0, count: size)
        var info = ma_focus_stack_v1()
        info.struct_size = UInt32(MemoryLayout<ma_focus_stack_v1>.size)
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
                        index.withUnsafeMutableBufferPointer { idx -> UInt32 in
                            ma_focus_stack_gray8(context, p.baseAddress, UInt32(v.count), out.baseAddress, idx.baseAddress,
                                                 out.count, &info)
                        }
                    }
                }
            }
        }
        let dx = withUnsafeBytes(of: info.dx) { Array($0.bindMemory(to: Int32.self)) }
        let dy = withUnsafeBytes(of: info.dy) { Array($0.bindMemory(to: Int32.self)) }
        return Result(status: status, width: Int(info.width), height: Int(info.height), referenceFrame: Int(info.reference_frame),
                      unalignedMask: Int(info.unaligned_mask), undeterminedPixels: Int(info.undetermined_pixels),
                      shifts: frames.indices.map { [Int(dx[$0]), Int(dy[$0])] },
                      pixels: status == EngineBridge.ok ? output : nil, index: status == EngineBridge.ok ? index : nil)
    }
}
