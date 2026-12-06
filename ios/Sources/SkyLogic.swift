import Foundation
import MicroAstraCore

/// B25 sky map and pointing wording and geometry, shared with Android through shared/conformance/sky_logic.json.
/// Positions come from the engine (SkyBridge); this file only formats, projects and converts sensor attitude.
public enum SkyText {
    public static let bodyNames = ["Sun", "Moon", "Mercury", "Venus", "Mars", "Jupiter", "Saturn", "Uranus", "Neptune"]
    private static let points = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
    private static func wrap(_ a: Double) -> Double { (a.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) }
    private static func whole(_ v: Double) -> Int { Int(v.rounded()) }

    /// 16-point compass direction of an azimuth (degrees from north through east).
    public static func direction(_ azimuthDeg: Double) -> String { points[whole(wrap(azimuthDeg) / 22.5) % 16] }

    public static func position(azimuthDeg: Double, altitudeDeg: Double) -> String {
        altitudeDeg < 0 ? "below the horizon, \(direction(azimuthDeg))"
            : "\(whole(altitudeDeg))° up, \(direction(azimuthDeg)) (\(whole(wrap(azimuthDeg)) % 360)°)"
    }

    public static func magnitude(_ m: Double) -> String { String(format: "mag %.1f", locale: Locale(identifier: "en_US_POSIX"), m) }

    public static func sunWarning(separationDeg: Double) -> String {
        "The Sun is up, about \(whole(separationDeg))° from where the phone points. Turn away from the Sun. Nothing is identified near it."
    }

    public static func identified(name: String, magnitude m: Double, azimuthDeg: Double, altitudeDeg: Double, radiusDeg: Double) -> String {
        "Brightest catalogued object within \(whole(radiusDeg))° of where the phone points: \(name) (\(magnitude(m)), "
            + "\(position(azimuthDeg: azimuthDeg, altitudeDeg: altitudeDeg))). The phone's compass can be off by that much, so check by eye."
    }

    public static func ambiguous(names: [String], radiusDeg: Double) -> String {
        "Several objects of similar brightness within \(whole(radiusDeg))°: \(names.prefix(4).joined(separator: ", ")). Not identified."
    }

    public static func nothing(radiusDeg: Double) -> String {
        "No catalogued object brighter than magnitude 4.5 within \(whole(radiusDeg))° of where the phone points."
    }

    public static let compassUnreliable = "The compass is not reliable right now. Move the phone in a figure of eight away from metal, then try again."

    public static let limitations = "Positions are computed on this phone from built-in tables (Sun, Moon, planets and 921 stars to magnitude 4.5), "
        + "accurate to about 0.4° for the Moon and 0.2° or better for the rest; altitude has no allowance for atmospheric refraction. "
        + "Identification uses the phone's compass and tilt sensors, which are often several degrees off. Never point at the Sun."
}

private func round6(_ v: Double) -> Double { (v * 1e6).rounded() / 1e6 + 0.0 }

/// Polar sky map: zenith at the centre, horizon on the unit circle, north up and east to the left (as seen looking up).
public enum SkyMapProjection {
    /// (x, y) in the unit disc, y downwards; nil below the horizon.
    public static func project(azimuthDeg: Double, altitudeDeg: Double) -> (Double, Double)? {
        guard altitudeDeg >= 0 else { return nil }
        let r = (90 - min(altitudeDeg, 90)) / 90
        let a = azimuthDeg * .pi / 180
        return (round6(-r * sin(a)), round6(-r * cos(a)))
    }

    /// Dot radius (fraction of the map radius) for a magnitude: brighter is larger, clamped.
    public static func dot(_ magnitude: Double) -> Double { round6(min(max(0.022 - 0.0035 * magnitude, 0.006), 0.03)) }
}

/// Where the back camera points, from the platform's attitude, and how far that can be trusted.
public enum SkyPointing {
    public struct Direction: Equatable { public let azimuthDeg: Double; public let altitudeDeg: Double }

    /// Android: row-major device-to-world matrix (x east, y north, z up); the back camera looks along device -z.
    public static func fromAndroid(_ r: [Double], declinationDeg: Double) -> Direction? {
        guard r.count >= 9 else { return nil }
        return direction(east: -r[2], north: -r[5], up: -r[8], declinationDeg: declinationDeg)
    }

    /// iOS: CMAttitude.rotationMatrix (row-major m11...m33) in the xTrueNorthZVertical frame (x true north, y west,
    /// z up), read as reference to device, so the camera direction -z is -(m31, m32, m33).
    public static func fromIos(_ m: [Double]) -> Direction? {
        guard m.count >= 9 else { return nil }
        return direction(east: m[7], north: -m[6], up: -m[8], declinationDeg: 0)
    }

    private static func direction(east: Double, north: Double, up: Double, declinationDeg: Double) -> Direction? {
        let n = (east * east + north * north + up * up).squareRoot()
        guard n > 1e-9 else { return nil }
        // Straight up or down the azimuth is undefined; report north.
        let raw = (north * north + east * east).squareRoot() < 1e-9 * n ? 0 : atan2(east, north) * 180 / .pi + declinationDeg
        let az = (raw.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        let alt = asin(min(max(up / n, -1), 1)) * 180 / .pi
        return Direction(azimuthDeg: round6(az), altitudeDeg: round6(alt))
    }

    /// Search radius for a heading accuracy in degrees: accuracy + 5, at least 8; nil (do not identify) when unknown or above 30.
    public static func radius(headingAccuracyDeg a: Double) -> Double? { a >= 0 && a <= 30 ? max(8, a + 5) : nil }

    /// Android SensorManager accuracy status as degrees, -1 when unreliable (kept for the shared fixture).
    public static func androidAccuracyDeg(_ status: Int) -> Double {
        switch status { case 3: return 5; case 2: return 10; case 1: return 20; default: return -1 }
    }
}

/// Observer location typed by the person or read once from coarse location, kept to 0.1° (about 11 km).
public enum SkyLocation {
    public struct Place: Equatable {
        public let latitudeDeg: Double
        public let longitudeDeg: Double
        public var text: String {
            String(format: "%.1f°%@, %.1f°%@", locale: Locale(identifier: "en_US_POSIX"), abs(latitudeDeg), latitudeDeg >= 0 ? "N" : "S",
                   abs(longitudeDeg), longitudeDeg >= 0 ? "E" : "W")
        }
        public var stored: String { String(format: "%.1f,%.1f", locale: Locale(identifier: "en_US_POSIX"), latitudeDeg, longitudeDeg) }
    }

    /// Rounds to 0.1° and validates; nil when out of range.
    public static func place(latitudeDeg: Double, longitudeDeg: Double) -> Place? {
        guard latitudeDeg.isFinite, longitudeDeg.isFinite, abs(latitudeDeg) <= 90, abs(longitudeDeg) <= 180 else { return nil }
        return Place(latitudeDeg: (latitudeDeg * 10).rounded() / 10 + 0.0, longitudeDeg: (longitudeDeg * 10).rounded() / 10 + 0.0)
    }

    /// "51.5, -0.1" or "51.5 -0.1" (decimal degrees, north and east positive); nil when not two valid numbers.
    public static func parse(_ text: String) -> Place? {
        let parts = text.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace }).map(String.init)
        guard parts.count == 2, let lat = Double(parts[0]), let lon = Double(parts[1]) else { return nil }
        return place(latitudeDeg: lat, longitudeDeg: lon)
    }
}

/// Swift binding to B25 sky positions and pointing identification in the shared C++ engine (core/src/sky.cpp).
public enum SkyBridge {
    public static let sun: Int32 = 0
    public static let moon: Int32 = 1
    public static let star: Int32 = 9

    public struct SkyObject: Equatable {
        public let kind: Int32
        public let id: Int32
        public let catalogue: Int32
        public let raDeg: Double
        public let decDeg: Double
        public let azimuthDeg: Double
        public let altitudeDeg: Double
        public let magnitude: Double
        public let distanceAu: Double
        public let separationDeg: Double
        public var name: String {
            kind == SkyBridge.star ? (SkyBridge.starName(catalogue) ?? "HIP \(id)") : (Int(kind) < SkyText.bodyNames.count ? SkyText.bodyNames[Int(kind)] : "Object")
        }
        init(_ o: ma_sky_object_v1) {
            kind = o.kind; id = o.id; catalogue = o.catalogue; raDeg = o.ra_deg; decDeg = o.dec_deg; azimuthDeg = o.azimuth_deg
            altitudeDeg = o.altitude_deg; magnitude = o.magnitude; distanceAu = o.distance_au; separationDeg = o.separation_deg
        }
    }

    private static func observer(_ lat: Double, _ lon: Double) -> ma_observer_v1 {
        ma_observer_v1(struct_size: UInt32(MemoryLayout<ma_observer_v1>.size), abi_version: ma_abi_version(), latitude_deg: lat, longitude_deg: lon)
    }

    private static func blank(_ n: Int) -> [ma_sky_object_v1] {
        var o = ma_sky_object_v1()
        o.struct_size = UInt32(MemoryLayout<ma_sky_object_v1>.size)
        o.abi_version = ma_abi_version()
        return [ma_sky_object_v1](repeating: o, count: max(n, 0))
    }

    public static func body(_ body: Int32, unixSeconds: Double, latitudeDeg: Double, longitudeDeg: Double) -> (status: UInt32, body: SkyObject?) {
        var obs = observer(latitudeDeg, longitudeDeg)
        var out = blank(1)[0]
        let status = ma_sky_body(body, unixSeconds, &obs, &out)
        return (status, status == EngineBridge.ok ? SkyObject(out) : nil)
    }

    public static func objects(unixSeconds: Double, latitudeDeg: Double, longitudeDeg: Double, minAltitudeDeg: Double, maxMagnitude: Double,
                               capacity: Int = 1000) -> (status: UInt32, total: Int, objects: [SkyObject]) {
        var obs = observer(latitudeDeg, longitudeDeg)
        var out = blank(capacity)
        var total: UInt32 = 0
        let status = out.withUnsafeMutableBufferPointer { p in
            ma_sky_objects(unixSeconds, &obs, minAltitudeDeg, maxMagnitude, p.baseAddress, UInt32(p.count), &total)
        }
        let written = status == EngineBridge.ok ? min(Int(total), out.count) : 0
        return (status, Int(total), out.prefix(written).map(SkyObject.init))
    }

    public struct Identification: Equatable {
        public let status: UInt32
        public let total: Int
        public let identified: Int
        public let sunWarning: Bool
        public let sunSeparationDeg: Double
        public let candidates: [SkyObject]
        public var named: SkyObject? { identified >= 0 && identified < candidates.count ? candidates[identified] : nil }
    }

    public static func identify(unixSeconds: Double, latitudeDeg: Double, longitudeDeg: Double, azimuthDeg: Double, altitudeDeg: Double,
                                radiusDeg: Double, capacity: Int = 16) -> Identification {
        var obs = observer(latitudeDeg, longitudeDeg)
        var out = blank(capacity)
        var info = ma_sky_identification_v1()
        info.struct_size = UInt32(MemoryLayout<ma_sky_identification_v1>.size)
        info.abi_version = ma_abi_version()
        let status = out.withUnsafeMutableBufferPointer { p in
            ma_sky_identify(unixSeconds, &obs, azimuthDeg, altitudeDeg, radiusDeg, p.baseAddress, UInt32(p.count), &info)
        }
        return Identification(status: status, total: Int(info.candidates_total), identified: Int(info.identified), sunWarning: info.sun_warning == 1,
                              sunSeparationDeg: info.sun_separation_deg, candidates: out.prefix(Int(info.candidates_written)).map(SkyObject.init))
    }

    /// The message for an identification, in SkyText wording.
    public static func message(_ r: Identification, radiusDeg: Double) -> String {
        if r.sunWarning { return SkyText.sunWarning(separationDeg: r.sunSeparationDeg) }
        if let n = r.named { return SkyText.identified(name: n.name, magnitude: n.magnitude, azimuthDeg: n.azimuthDeg, altitudeDeg: n.altitudeDeg, radiusDeg: radiusDeg) }
        if !r.candidates.isEmpty { return SkyText.ambiguous(names: r.candidates.map(\.name), radiusDeg: radiusDeg) }
        return SkyText.nothing(radiusDeg: radiusDeg)
    }

    public static var catalogueSize: Int { Int(ma_sky_catalogue_size()) }

    public static func starName(_ index: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 64)
        guard ma_sky_star_name(index, &buf, UInt32(buf.count)) == EngineBridge.ok else { return nil }
        return String(cString: buf)
    }
}
