import MicroAstraCore

/// Swift binding to the shared C++ engine (core/). Thin by design: registration and stacking run in
/// C++ so Android and iOS execute the same code. Synthetic-tested only; outputs are engineering
/// results, not measurements.
public enum EngineBridge {
    public static let ok: UInt32 = 0
    public static let invalidArgument: UInt32 = 1
    public static let ambiguous: UInt32 = 7
    public static let maxRadius = 4
    public static let maxFrames = 8
    /// Burst stack geometry from core/include/microastra.h (MA_BURST_BORDER, MA_BURST_MIN_SIZE).
    public static let burstBorder = 20
    public static let burstMinSize = 64

    public static var abiVersion: UInt32 { ma_abi_version() }
    public static var capabilityFlags: UInt64 {
        var flags: UInt64 = 0
        return ma_query_capabilities(ma_abi_version(), &flags) == 0 ? flags : 0
    }
    // Restricted research reference operation only; no scientific image generation.
    public static var referenceComparisonAvailable: Bool {
        ma_reference_operation_status(ma_abi_version(), UInt32(MA_REF_COMPARE_GRAY8)) == 0
    }

    /// Shift such that moving(x + dx, y + dy) best matches reference(x, y).
    public struct Registration: Equatable { public let status: UInt32; public let dx: Int; public let dy: Int }

    public struct Stack: Equatable {
        public let status: UInt32
        public let width: Int
        public let height: Int
        public let shifts: [[Int]]
        public let failedFrame: Int
        public let pixels: [UInt8]?
    }

    private static func withFrames<R>(_ frames: [[UInt8]], width: Int, height: Int,
                                      _ body: ([ma_frame_v1]) -> R) -> R? {
        guard width > 0, height > 0, frames.allSatisfy({ $0.count == width * height }) else { return nil }
        // Copy into one contiguous buffer whose lifetime spans the engine call.
        let joined = frames.flatMap { $0 }
        return joined.withUnsafeBufferPointer { all -> R in
            let views = frames.indices.map { i -> ma_frame_v1 in
                ma_frame_v1(struct_size: UInt32(MemoryLayout<ma_frame_v1>.size), abi_version: ma_abi_version(),
                            width: UInt32(width), height: UInt32(height), pixel_format: UInt32(MA_FORMAT_GRAY8),
                            colour_space: UInt32(MA_COLOUR_LINEAR_GRAY), row_stride_bytes: width,
                            buffer_size_bytes: width * height,
                            data: all.baseAddress.map { $0 + i * width * height },
                            timestamp_ns: -1 /* MA_TIMESTAMP_UNKNOWN */, calibration_valid: 0)
            }
            return body(views)
        }
    }

    private static func withContext<R>(_ body: (OpaquePointer) -> R) -> R? {
        var ctx: OpaquePointer?
        guard ma_context_create(&ctx) == 0, let context = ctx else { return nil }
        defer { ma_context_destroy(context) }
        return body(context)
    }

    public static func register(reference: [UInt8], moving: [UInt8], width: Int, height: Int, radius: Int) -> Registration {
        let invalid = Registration(status: invalidArgument, dx: 0, dy: 0)
        guard (1...maxRadius).contains(radius) else { return invalid }
        return withFrames([reference, moving], width: width, height: height) { views -> Registration in
            var a = views[0], b = views[1]
            var out = ma_registration_v1()
            out.struct_size = UInt32(MemoryLayout<ma_registration_v1>.size)
            out.abi_version = ma_abi_version()
            let status = withContext { ma_register_translation_gray8($0, &a, &b, UInt32(radius), &out) } ?? invalidArgument
            return Registration(status: status, dx: Int(out.dx), dy: Int(out.dy))
        } ?? invalid
    }

    public static func alignedStack(_ frames: [[UInt8]], width: Int, height: Int, radius: Int) -> Stack {
        let invalid = Stack(status: invalidArgument, width: 0, height: 0, shifts: [], failedFrame: 0, pixels: nil)
        let outWidth = width - 2 * radius, outHeight = height - 2 * radius
        guard (1...maxRadius).contains(radius), (2...maxFrames).contains(frames.count),
              outWidth > 0, outHeight > 0 else { return invalid }
        return withFrames(frames, width: width, height: height) { views -> Stack in
            var info = ma_stack_v1()
            info.struct_size = UInt32(MemoryLayout<ma_stack_v1>.size)
            info.abi_version = ma_abi_version()
            var output = [UInt8](repeating: 0, count: outWidth * outHeight)
            let status: UInt32 = views.withUnsafeBufferPointer { viewBuffer -> UInt32 in
                var pointers: [UnsafePointer<ma_frame_v1>?] = (0..<views.count).map { viewBuffer.baseAddress! + $0 }
                return output.withUnsafeMutableBufferPointer { out -> UInt32 in
                    pointers.withUnsafeMutableBufferPointer { p -> UInt32 in
                        withContext {
                            ma_aligned_stack_gray8($0, p.baseAddress, UInt32(views.count), UInt32(radius),
                                                   out.baseAddress, out.count, &info)
                        } ?? invalidArgument
                    }
                }
            }
            let dx = withUnsafeBytes(of: info.dx) { Array($0.bindMemory(to: Int32.self)) }
            let dy = withUnsafeBytes(of: info.dy) { Array($0.bindMemory(to: Int32.self)) }
            let shifts = (0..<frames.count).map { [Int(dx[$0]), Int(dy[$0])] }
            return Stack(status: status, width: Int(info.width), height: Int(info.height), shifts: shifts,
                         failedFrame: Int(info.failed_frame), pixels: status == ok ? output : nil)
        } ?? invalid
    }

    /// Result of the two-level burst stack; shifts are total shifts in input pixels.
    public struct Burst: Equatable {
        public let status: UInt32
        public let width: Int
        public let height: Int
        public let shifts: [[Int]]
        public let failedFrame: Int
        public let coarseAmbiguousMask: Int
        public let pixels: [UInt8]?
    }

    public static func burstStack(_ frames: [[UInt8]], width: Int, height: Int) -> Burst {
        let invalid = Burst(status: invalidArgument, width: 0, height: 0, shifts: [], failedFrame: 0,
                            coarseAmbiguousMask: 0, pixels: nil)
        guard (2...maxFrames).contains(frames.count), width >= burstMinSize, height >= burstMinSize else { return invalid }
        let outWidth = width - 2 * burstBorder, outHeight = height - 2 * burstBorder
        return withFrames(frames, width: width, height: height) { views -> Burst in
            var info = ma_burst_v1()
            info.struct_size = UInt32(MemoryLayout<ma_burst_v1>.size)
            info.abi_version = ma_abi_version()
            var output = [UInt8](repeating: 0, count: outWidth * outHeight)
            let status: UInt32 = views.withUnsafeBufferPointer { viewBuffer -> UInt32 in
                var pointers: [UnsafePointer<ma_frame_v1>?] = (0..<views.count).map { viewBuffer.baseAddress! + $0 }
                return output.withUnsafeMutableBufferPointer { out -> UInt32 in
                    pointers.withUnsafeMutableBufferPointer { p -> UInt32 in
                        withContext {
                            ma_burst_stack_gray8($0, p.baseAddress, UInt32(views.count), out.baseAddress, out.count, &info)
                        } ?? invalidArgument
                    }
                }
            }
            let dx = withUnsafeBytes(of: info.dx) { Array($0.bindMemory(to: Int32.self)) }
            let dy = withUnsafeBytes(of: info.dy) { Array($0.bindMemory(to: Int32.self)) }
            let shifts = (0..<frames.count).map { [Int(dx[$0]), Int(dy[$0])] }
            return Burst(status: status, width: Int(info.width), height: Int(info.height), shifts: shifts,
                         failedFrame: Int(info.failed_frame), coarseAmbiguousMask: Int(info.coarse_ambiguous_mask),
                         pixels: status == ok ? output : nil)
        } ?? invalid
    }
}
