import Foundation

/// Readable instrument values. Platform-neutral so `swift test` runs it on macOS; mirrors Android
/// InstrumentFormat.kt and is checked against shared/conformance/app_logic.json on both platforms.
enum InstrumentFormat {
    /// Display zoom with one decimal place, e.g. "2.5×".
    static func zoom(_ value: Double) -> String { String(format: "%.1f×", value) }
    static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
    /// Exposure time from nanoseconds in a readable unit with at most 3 significant figures.
    static func exposure(ns: Double) -> String {
        let (v, unit): (Double, String) = ns >= 1e9 ? (ns / 1e9, "s") : ns >= 1e6 ? (ns / 1e6, "ms") : ns >= 1e3 ? (ns / 1e3, "µs") : (ns, "ns")
        return String(format: "%.3g %@", v, unit)
    }
    static func iso(_ value: Double) -> String { "ISO \(Int(value.rounded()))" }
    static func date(_ millis: Int64) -> String {
        Date(timeIntervalSince1970: Double(millis) / 1000).formatted(date: .abbreviated, time: .shortened)
    }
    /// Decimal (1000-based) size with the same rounding as Android (shared/conformance/app_logic.json).
    static func bytes(_ count: Int) -> String {
        func one(_ v: Double) -> String {
            if v >= 100 { return "\(Int(v.rounded()))" }
            let text = String(format: "%.1f", v)
            return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
        }
        switch count {
        case ..<1000: return "\(count) bytes"
        case ..<1_000_000: return "\(one(Double(count) / 1e3)) KB"
        case ..<1_000_000_000: return "\(one(Double(count) / 1e6)) MB"
        default: return "\(one(Double(count) / 1e9)) GB"
        }
    }
}
