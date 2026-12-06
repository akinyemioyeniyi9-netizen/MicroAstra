import CryptoKit
import Foundation
import XCTest
@testable import MicroAstraFoundation

/// B23: runs shared/conformance/engine_star_stack.json and star_logic.json, as Android StarStackConformanceTest does.
final class StarStackTests: XCTestCase {
    private func load(_ name: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/conformance").appendingPathComponent(name)
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }

    private func hex(_ s: String) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(s.count / 2)
        var i = s.startIndex
        while i < s.endIndex {
            let j = s.index(i, offsetBy: 2)
            out.append(UInt8(s[i..<j], radix: 16)!)
            i = j
        }
        return out
    }

    private func num(_ v: Any?) -> Double { (v as! NSNumber).doubleValue }

    func testEngineStarStackFixture() throws {
        let f = try load("engine_star_stack.json")
        let codes = f["status_codes"] as! [String: Int]
        for c in f["cases"] as! [[String: Any]] {
            let frames = (c["frames_hex"] as! [String]).map(hex)
            let r = StarStackBridge.stack(frames, width: c["width"] as! Int, height: c["height"] as! Int)
            let name = c["name"] as! String
            XCTAssertEqual(Int(r.status), codes[c["expected_status"] as! String], name)
            XCTAssertEqual(r.referenceFrame, c["expected_reference"] as! Int, name)
            XCTAssertEqual(Int(r.alignedMask), c["expected_aligned_mask"] as! Int, name)
            for i in frames.indices {
                XCTAssertEqual(r.transforms[i].angleDeg, num((c["expected_angle_deg"] as! [Any])[i]), accuracy: 2e-6, name)
                XCTAssertEqual(r.transforms[i].dx, num((c["expected_dx"] as! [Any])[i]), accuracy: 2e-6, name)
                XCTAssertEqual(r.transforms[i].dy, num((c["expected_dy"] as! [Any])[i]), accuracy: 2e-6, name)
            }
            if let expected = c["expected_pixels_sha256"] as? String {
                let digest = SHA256.hash(data: Data(r.pixels ?? [])).map { String(format: "%02x", $0) }.joined()
                XCTAssertEqual(digest, expected, name)
            } else {
                XCTAssertNil(r.pixels, name)
            }
        }
        XCTAssertEqual(StarStackBridge.stack([[UInt8](repeating: 0, count: 4096)], width: 64, height: 64).status, EngineBridge.invalidArgument)
        let a = StarStackBridge.angle(Intrinsics.Pinhole(fx: 1000, fy: 1000, cx: 500, cy: 400, focalURel: 0), x0: 500, y0: 400, x1: 1500, y1: 400, pointUPx: 0)
        XCTAssertEqual(a.status, EngineBridge.ok)
        XCTAssertEqual(a.degrees, 45, accuracy: 1e-9)
    }

    func testStarLogic() throws {
        let f = try load("star_logic.json")
        for c in f["field_of_view"] as! [[String: Any]] {
            let got = Intrinsics.fieldOfViewDeg(focalMm: num(c["focal_mm"]), sensorLongMm: num(c["sensor_long_mm"]))
            if let e = c["expected"] as? NSNumber { XCTAssertEqual(got ?? .nan, e.doubleValue, accuracy: 1e-9) } else { XCTAssertNil(got) }
        }
        for c in f["intrinsics"] as! [[String: Any]] {
            let got = Intrinsics.fromFieldOfView(num(c["fov_deg"]), width: c["width"] as! Int, height: c["height"] as! Int, zoom: num(c["zoom"]))
            if let e = c["expected"] as? [String: Any] {
                let g = try XCTUnwrap(got)
                XCTAssertEqual(g.fx, num(e["f"]), accuracy: 1e-9)
                XCTAssertEqual(g.fy, num(e["f"]), accuracy: 1e-9)
                XCTAssertEqual(g.cx, num(e["cx"]))
                XCTAssertEqual(g.cy, num(e["cy"]))
                XCTAssertEqual(g.focalURel, num(e["u"]))
            } else {
                XCTAssertNil(got)
            }
        }
        let p = f["provenance"] as! [String: String]
        XCTAssertEqual(CaptureMode.stars.operation, p["operation"])
        XCTAssertEqual(Provenance.limitationsText(.stars), p["limitations"])
        for c in f["format_angle"] as! [[String: Any]] {
            XCTAssertEqual(Intrinsics.formatAngle(degrees: num(c["deg"]), standardUncertaintyDeg: num(c["u"])), c["expected"] as! String)
        }
        for c in f["summary"] as! [[String: Any]] {
            XCTAssertEqual(StarSummary.message(status: UInt32(c["status"] as! Int), frames: c["frames"] as! Int, aligned: c["aligned"] as! Int,
                                               starsReference: c["stars"] as! Int, width: c["width"] as! Int, height: c["height"] as! Int),
                           c["expected"] as! String)
        }
    }
}
