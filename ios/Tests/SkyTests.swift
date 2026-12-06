import Foundation
import XCTest
@testable import MicroAstraFoundation

/// B25: runs shared/conformance/engine_sky.json and sky_logic.json, as Android SkyConformanceTest does.
final class SkyTests: XCTestCase {
    private func load(_ name: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/conformance").appendingPathComponent(name)
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }

    private func num(_ v: Any?) -> Double { (v as! NSNumber).doubleValue }
    private func int(_ v: Any?) -> Int { (v as! NSNumber).intValue }
    private func cases(_ f: [String: Any], _ key: String) -> [[String: Any]] { f[key] as! [[String: Any]] }

    func testEngineSkyFixture() throws {
        let f = try load("engine_sky.json")
        XCTAssertEqual(SkyBridge.catalogueSize, int(f["catalogue_size"]))
        for c in cases(f, "bodies") {
            let r = SkyBridge.body(Int32(int(c["body"])), unixSeconds: num(c["unix"]), latitudeDeg: num(c["latitude"]), longitudeDeg: num(c["longitude"]))
            XCTAssertEqual(r.status, EngineBridge.ok)
            let b = try XCTUnwrap(r.body)
            XCTAssertEqual(b.azimuthDeg, num(c["azimuth"]), accuracy: 1e-9)
            XCTAssertEqual(b.altitudeDeg, num(c["altitude"]), accuracy: 1e-9)
            XCTAssertEqual(b.magnitude, num(c["magnitude"]), accuracy: 1e-9)
        }
        for c in cases(f, "identify") {
            let r = SkyBridge.identify(unixSeconds: num(c["unix"]), latitudeDeg: num(c["latitude"]), longitudeDeg: num(c["longitude"]),
                                       azimuthDeg: num(c["azimuth"]), altitudeDeg: num(c["altitude"]), radiusDeg: num(c["radius"]))
            XCTAssertEqual(r.status, EngineBridge.ok)
            XCTAssertEqual(r.identified, int(c["expected_identified"]))
            XCTAssertEqual(r.total, int(c["expected_total"]))
            XCTAssertEqual(r.sunWarning, int(c["expected_sun_warning"]) == 1)
            if let first = c["expected_first"] as? [NSNumber] {
                XCTAssertEqual(Int(r.candidates[0].kind), first[0].intValue)
                XCTAssertEqual(Int(r.candidates[0].id), first[1].intValue)
            } else { XCTAssertTrue(r.candidates.isEmpty) }
        }
        for c in cases(f, "names") { XCTAssertEqual(SkyBridge.starName(Int32(int(c["catalogue"]))), c["expected"] as? String) }
        XCTAssertEqual(SkyBridge.body(9, unixSeconds: 1.7e9, latitudeDeg: 0, longitudeDeg: 0).status, EngineBridge.invalidArgument)
        XCTAssertEqual(SkyBridge.identify(unixSeconds: 1.7e9, latitudeDeg: 0, longitudeDeg: 0, azimuthDeg: 0, altitudeDeg: 30, radiusDeg: 0.5).status,
                       EngineBridge.invalidArgument)
        XCTAssertNil(SkyBridge.starName(-1))
        let all = SkyBridge.objects(unixSeconds: 1765000000, latitudeDeg: 51.5, longitudeDeg: -0.13, minAltitudeDeg: 10, maxMagnitude: 3)
        XCTAssertEqual(all.status, EngineBridge.ok)
        XCTAssertEqual(all.total, all.objects.count)
    }

    func testSkyLogicFixture() throws {
        let f = try load("sky_logic.json")
        for c in cases(f, "direction") { XCTAssertEqual(SkyText.direction(num(c["azimuth"])), c["expected"] as! String) }
        for c in cases(f, "position") {
            XCTAssertEqual(SkyText.position(azimuthDeg: num(c["azimuth"]), altitudeDeg: num(c["altitude"])), c["expected"] as! String)
        }
        for c in cases(f, "magnitude") { XCTAssertEqual(SkyText.magnitude(num(c["value"])), c["expected"] as! String) }
        let m = f["messages"] as! [String: [String: Any]]
        XCTAssertEqual(SkyText.sunWarning(separationDeg: num(m["sun_warning"]!["separation"])), m["sun_warning"]!["expected"] as! String)
        let i = m["identified"]!
        XCTAssertEqual(SkyText.identified(name: i["name"] as! String, magnitude: num(i["magnitude"]), azimuthDeg: num(i["azimuth"]),
                                          altitudeDeg: num(i["altitude"]), radiusDeg: num(i["radius"])), i["expected"] as! String)
        let a = m["ambiguous"]!
        XCTAssertEqual(SkyText.ambiguous(names: a["names"] as! [String], radiusDeg: num(a["radius"])), a["expected"] as! String)
        XCTAssertEqual(SkyText.nothing(radiusDeg: num(m["nothing"]!["radius"])), m["nothing"]!["expected"] as! String)
        for c in cases(f, "project") {
            let p = SkyMapProjection.project(azimuthDeg: num(c["azimuth"]), altitudeDeg: num(c["altitude"]))
            if let e = c["expected"] as? [NSNumber] {
                XCTAssertEqual(p!.0, e[0].doubleValue, accuracy: 1e-9); XCTAssertEqual(p!.1, e[1].doubleValue, accuracy: 1e-9)
            } else { XCTAssertNil(p) }
        }
        for c in cases(f, "dot") { XCTAssertEqual(SkyMapProjection.dot(num(c["magnitude"])), num(c["expected"]), accuracy: 1e-9) }
        for c in cases(f, "android_pointing") {
            let d = try XCTUnwrap(SkyPointing.fromAndroid((c["matrix"] as! [NSNumber]).map(\.doubleValue), declinationDeg: num(c["declination"])))
            let e = c["expected"] as! [NSNumber]
            XCTAssertEqual(d.azimuthDeg, e[0].doubleValue, accuracy: 1e-6, c["name"] as! String)
            XCTAssertEqual(d.altitudeDeg, e[1].doubleValue, accuracy: 1e-6, c["name"] as! String)
        }
        for c in cases(f, "ios_pointing") {
            let d = try XCTUnwrap(SkyPointing.fromIos((c["matrix"] as! [NSNumber]).map(\.doubleValue)))
            let e = c["expected"] as! [NSNumber]
            XCTAssertEqual(d.azimuthDeg, e[0].doubleValue, accuracy: 1e-6, c["name"] as! String)
            XCTAssertEqual(d.altitudeDeg, e[1].doubleValue, accuracy: 1e-6, c["name"] as! String)
        }
        for c in cases(f, "radius") { XCTAssertEqual(SkyPointing.radius(headingAccuracyDeg: num(c["accuracy"])), (c["expected"] as? NSNumber)?.doubleValue) }
        for c in cases(f, "android_accuracy") { XCTAssertEqual(SkyPointing.androidAccuracyDeg(int(c["status"])), num(c["expected"])) }
        for c in cases(f, "parse") {
            let p = SkyLocation.parse(c["text"] as! String)
            if let e = c["expected"] as? [NSNumber] {
                XCTAssertEqual(p?.latitudeDeg, e[0].doubleValue); XCTAssertEqual(p?.longitudeDeg, e[1].doubleValue)
                XCTAssertEqual(p?.text, c["text_expected"] as? String)
            } else { XCTAssertNil(p, c["text"] as! String) }
        }
    }
}
