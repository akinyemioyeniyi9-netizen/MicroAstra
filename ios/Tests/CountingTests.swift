import CryptoKit
import Foundation
import XCTest
@testable import MicroAstraFoundation

/// B22: runs shared/conformance/engine_counting.json and counting_logic.json, as Android
/// CountingConformanceTest does.
final class CountingTests: XCTestCase {
    private static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("shared/conformance")

    private func load(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: Self.directory.appendingPathComponent(name))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private static func bytes(_ hex: String) -> [UInt8] {
        var out: [UInt8] = []
        var i = hex.startIndex
        while i < hex.endIndex {
            let n = hex.index(i, offsetBy: 2)
            out.append(UInt8(hex[i..<n], radix: 16)!)
            i = n
        }
        return out
    }

    func testEngineCountingFixture() throws {
        let f = try load("engine_counting.json")
        let codes = f["status_codes"] as! [String: Int]
        for c in f["cases"] as! [[String: Any]] {
            let name = c["name"] as! String
            let r = CountingBridge.count(pixels: Self.bytes(c["pixels_hex"] as! String), width: c["width"] as! Int,
                                         height: c["height"] as! Int, polarity: UInt32(c["polarity"] as! Int),
                                         minAreaPx: UInt32(c["min_area_px"] as! Int))
            XCTAssertEqual(Int(r.status), codes[c["expected_status"] as! String], name)
            XCTAssertEqual(r.counted, c["expected_counted"] as? Int, name)
            XCTAssertEqual(r.countLow, c["expected_count_low"] as? Int, name)
            XCTAssertEqual(r.countHigh, c["expected_count_high"] as? Int, name)
            XCTAssertEqual(r.unresolved, c["expected_unresolved"] as? Int, name)
            XCTAssertEqual(r.edge, c["expected_edge"] as? Int, name)
            XCTAssertEqual(r.objectsTotal, c["expected_objects_total"] as? Int, name)
            let joined = r.objects.map { String(format: "%.6f,%.6f,%ld,%ld", locale: Locale(identifier: "en_US_POSIX"), $0.cx, $0.cy, $0.areaPx, Int($0.flags)) }
                .joined(separator: ";")
            let sha = SHA256.hash(data: Data(joined.utf8)).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(sha, c["expected_objects_sha256"] as? String, name)
        }
        XCTAssertEqual(CountingBridge.count(pixels: [0, 0, 0, 0], width: 2, height: 2, minAreaPx: 0).status, EngineBridge.invalidArgument)
    }

    func testSummaryWording() throws {
        for c in try load("counting_logic.json")["summary"] as! [[String: Any]] {
            XCTAssertEqual(CountingBridge.summary(status: UInt32(c["status"] as! Int), countLow: c["low"] as! Int,
                                                  countHigh: c["high"] as! Int, clumps: c["clumps"] as! Int,
                                                  unresolved: c["unresolved"] as! Int, edge: c["edge"] as! Int,
                                                  medianAreaPx: (c["median"] as! NSNumber).doubleValue,
                                                  umPerPx: (c["um"] as? NSNumber)?.doubleValue),
                           c["expected"] as? String)
        }
    }
}
