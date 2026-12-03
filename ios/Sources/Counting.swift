import Foundation
import MicroAstraCore

/// Swift binding to B22 object counting in the shared C++ engine (core/src/counting.cpp), plus the
/// shared wording of a count (shared/conformance/counting_logic.json). Counting is of image regions;
/// it is not identification and carries no biological or medical claim.
public enum CountingBridge {
    public static let polarityAuto: UInt32 = 0
    public static let polarityDark: UInt32 = 1
    public static let polarityBright: UInt32 = 2
    public static let counted: UInt32 = 1
    public static let clump: UInt32 = 2
    public static let unresolved: UInt32 = 4
    public static let edge: UInt32 = 8
    public static let defaultMinArea: UInt32 = 12

    public struct Item: Equatable { public let cx: Double; public let cy: Double; public let areaPx: Int; public let flags: UInt32 }

    public struct Count: Equatable {
        public let status: UInt32
        public let polarity: UInt32
        public let threshold: Int
        public let separability: Double
        public let counted: Int
        public let clumps: Int
        public let countLow: Int
        public let countHigh: Int
        public let unresolved: Int
        public let edge: Int
        public let medianAreaPx: Double
        public let objectsTotal: Int
        public let objects: [Item]
    }

    public static func count(pixels: [UInt8], width: Int, height: Int, polarity: UInt32 = polarityAuto,
                             minAreaPx: UInt32 = defaultMinArea, capacity: Int = 4096) -> Count {
        var info = ma_count_v1()
        info.struct_size = UInt32(MemoryLayout<ma_count_v1>.size)
        info.abi_version = ma_abi_version()
        var objects = [ma_object_v1](repeating: ma_object_v1(), count: max(0, capacity))
        var status = EngineBridge.invalidArgument
        if width > 0, height > 0, pixels.count == width * height, capacity >= 0 {
            var ctx: OpaquePointer?
            if ma_context_create(&ctx) == 0, let context = ctx {
                defer { ma_context_destroy(context) }
                status = pixels.withUnsafeBufferPointer { buffer -> UInt32 in
                    var frame = ma_frame_v1(struct_size: UInt32(MemoryLayout<ma_frame_v1>.size), abi_version: ma_abi_version(),
                                            width: UInt32(width), height: UInt32(height), pixel_format: UInt32(MA_FORMAT_GRAY8),
                                            colour_space: UInt32(MA_COLOUR_LINEAR_GRAY), row_stride_bytes: width,
                                            buffer_size_bytes: width * height, data: buffer.baseAddress,
                                            timestamp_ns: -1 /* MA_TIMESTAMP_UNKNOWN */, calibration_valid: 0)
                    return objects.withUnsafeMutableBufferPointer { out in
                        ma_count_objects_gray8(context, &frame, polarity, minAreaPx, capacity > 0 ? out.baseAddress : nil,
                                               UInt32(capacity), &info)
                    }
                }
            }
        }
        let items = objects.prefix(Int(info.objects_written)).map {
            Item(cx: $0.cx, cy: $0.cy, areaPx: Int($0.area_px), flags: $0.flags)
        }
        return Count(status: status, polarity: info.polarity, threshold: Int(info.threshold), separability: info.separability,
                     counted: Int(info.counted), clumps: Int(info.clumps), countLow: Int(info.count_low),
                     countHigh: Int(info.count_high), unresolved: Int(info.unresolved), edge: Int(info.edge),
                     medianAreaPx: info.median_area_px, objectsTotal: Int(info.objects_total), objects: Array(items))
    }

    /// Plain-language result. `umPerPx` only when a calibration applies to this image (ScaleMeasurement).
    public static func summary(status: UInt32, countLow: Int, countHigh: Int, clumps: Int, unresolved: Int, edge: Int,
                               medianAreaPx: Double, umPerPx: Double?) -> String {
        guard status == EngineBridge.ok else {
            return "Not counted: the image does not separate objects from the background clearly enough, or most objects are too small to resolve."
        }
        let noun = countHigh == 1 ? "object" : "objects"
        let head = countLow == countHigh ? "\(countLow) \(noun)" : "\(countLow)–\(countHigh) \(noun)"
        var notes: [String] = []
        if clumps > 0 { notes.append("\(clumps) may be touching objects") }
        if unresolved > 0 { notes.append("\(unresolved) too small to resolve, not counted") }
        if edge > 0 { notes.append("\(edge) at the edge, not counted") }
        let size = umPerPx.map { "median diameter \(ScaleMeasurement.fixed(2 * (medianAreaPx / Double.pi).squareRoot() * $0, 1)) µm" }
        return ([head] + (size.map { [$0] } ?? [])).joined(separator: ", ") + (notes.isEmpty ? "" : " (\(notes.joined(separator: "; ")))")
    }
}
