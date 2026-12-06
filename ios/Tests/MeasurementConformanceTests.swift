import Foundation
import XCTest
@testable import MicroAstraFoundation

/// B20: runs shared/conformance/measurement_logic.json and engine_measurement.json, which Android
/// MeasurementConformanceTest also runs. Pure logic and synthetic engine data only.
final class MeasurementConformanceTests: XCTestCase {
    private static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("shared/conformance")

    private func load(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: Self.directory.appendingPathComponent(name))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func num(_ value: Any?) -> Double { (value as! NSNumber).doubleValue }

    private func geometry(_ o: [String: Any]) -> ScaleMeasurement.Geometry {
        ScaleMeasurement.Geometry(cameraId: o["camera_id"] as! String, zoomRatio: num(o["zoom"]),
                                  focusDiopters: (o["focus_diopters"] as? NSNumber)?.doubleValue,
                                  width: o["width"] as! Int, height: o["height"] as! Int)
    }

    private func calibration(_ o: [String: Any]) -> ScaleMeasurement.Calibration {
        ScaleMeasurement.Calibration(geometry: geometry(o), umPerPx: 1, umPerPxU: 0.01, targetPitchUm: 1000,
                                     graduations: 10, createdEpochMs: 0)
    }

    func testApplicability() throws {
        let f = try load("measurement_logic.json")
        let cal = calibration(f["calibration"] as! [String: Any])
        for c in f["applicability"] as! [[String: Any]] {
            XCTAssertEqual(ScaleMeasurement.applicability(cal, image: geometry(c["image"] as! [String: Any])).rawValue,
                           c["expected"] as? String, c["name"] as? String ?? "")
        }
        let near = f["near_focus_calibration"] as! [String: Any]
        let nearCal = calibration(near)
        for c in f["near_focus_applicability"] as! [[String: Any]] {
            let g = geometry(near)
            let image = ScaleMeasurement.Geometry(cameraId: g.cameraId, zoomRatio: g.zoomRatio,
                                                  focusDiopters: num(c["image_focus_diopters"]), width: g.width, height: g.height)
            XCTAssertEqual(ScaleMeasurement.applicability(nearCal, image: image).rawValue, c["expected"] as? String)
        }
    }

    func testBurstFocus() throws {
        for c in try load("measurement_logic.json")["burst_focus"] as! [[String: Any]] {
            let values = (c["values"] as! [Any]).map { ($0 as? NSNumber)?.doubleValue }
            let got = ScaleMeasurement.burstFocus(values)
            if let expected = (c["expected"] as? NSNumber)?.doubleValue {
                XCTAssertEqual(got ?? .nan, expected, accuracy: 1e-12)
            } else {
                XCTAssertNil(got)
            }
        }
    }

    func testCaptureGeometryJSON() throws {
        for c in try load("measurement_logic.json")["capture_geometry_json"] as! [[String: Any]] {
            let focus = (c["focus"] as! [Any]).map { ($0 as? NSNumber)?.floatValue }
            let g = CaptureGeometry(cameraId: c["camera_id"] as! String, zoom: (c["zoom"] as! NSNumber).floatValue, focus: focus,
                                    nearestFocus: (c["nearest_focus"] as! NSNumber).floatValue, focusUnit: c["focus_unit"] as! String,
                                    fieldOfViewDeg: (c["field_of_view_deg"] as? NSNumber)?.doubleValue)
            XCTAssertEqual(g.json(), c["expected"] as! String)
            XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(g.json().utf8)))
            var p = ProvenanceInput(instrument: .microscope, createdMillis: 1, platform: "ios", mode: .single, lens: "Rear lens", framesRequested: 1,
                                    originals: [], engineAbi: nil, engineStatus: nil, workingWidth: nil, workingHeight: nil, shifts: nil,
                                    failedFrame: nil, resultWidth: nil, resultHeight: nil)
            let plain = Provenance.json(p)
            p.geometry = g
            XCTAssertEqual(Provenance.json(p), String(plain.dropLast()) + ",\"geometry\":\(g.json())}")
        }
    }

    func testFormatting() throws {
        let f = try load("measurement_logic.json")
        for c in f["format_length"] as! [[String: Any]] {
            XCTAssertEqual(ScaleMeasurement.formatLength(um: num(c["um"]), standardUncertaintyUm: num(c["u_um"])), c["expected"] as? String)
        }
        for c in f["format_bar"] as! [[String: Any]] {
            XCTAssertEqual(ScaleMeasurement.formatBar(um: num(c["um"])), c["expected"] as? String)
        }
    }

    func testEngineMeasurementFixture() throws {
        let f = try load("engine_measurement.json")
        let codes = f["status_codes"] as! [String: Int]
        for c in f["calibration"] as! [[String: Any]] {
            let name = c["name"] as! String
            let pixels = Self.bytes(c["pixels_hex"] as! String)
            let seg = (c["segment"] as! [NSNumber]).map(\.doubleValue)
            let r = MeasurementBridge.calibrate(pixels: pixels, width: c["width"] as! Int, height: c["height"] as! Int,
                                                segment: seg, pitchUm: num(c["pitch_um"]), pitchUUm: num(c["pitch_u_um"]))
            XCTAssertEqual(Int(r.status), codes[c["expected_status"] as! String], name)
            if r.status == EngineBridge.ok {
                XCTAssertEqual(r.periodPx, num(c["true_period_px"]), accuracy: num(c["period_tolerance_px"]), name)
                XCTAssertGreaterThan(r.periodUPx, 0)
                XCTAssertGreaterThan(r.umPerPxU, 0)
                XCTAssertEqual(r.umPerPx, num(c["pitch_um"]) / r.periodPx, accuracy: 1e-9)
            } else {
                XCTAssertEqual(r.umPerPx, 0)
            }
        }
        for c in f["length"] as! [[String: Any]] {
            let p = (c["points"] as! [NSNumber]).map(\.doubleValue)
            let r = MeasurementBridge.measure(umPerPx: num(c["um_per_px"]), umPerPxU: num(c["um_per_px_u"]), x0: p[0], y0: p[1],
                                              x1: p[2], y1: p[3], pointUPx: num(c["point_u_px"]))
            XCTAssertEqual(r.status, EngineBridge.ok)
            XCTAssertEqual(r.lengthUm, num(c["length_um"]), accuracy: 1e-9)
            XCTAssertEqual(r.lengthUUm, num(c["length_u_um"]), accuracy: 1e-9)
        }
        for c in f["scale_bar"] as! [[String: Any]] {
            let r = MeasurementBridge.scaleBar(umPerPx: num(c["um_per_px"]), imageWidth: c["width"] as! Int, fraction: num(c["fraction"]))
            XCTAssertEqual(r.status, EngineBridge.ok)
            XCTAssertEqual(r.lengthUm, num(c["length_um"]), accuracy: 1e-9)
        }
        XCTAssertEqual(MeasurementBridge.scaleBar(umPerPx: 0, imageWidth: 100).status, EngineBridge.invalidArgument)
    }

    func testCalibrationStoreRoundTripReplaceAndDelete() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = CalibrationStore(file: dir.appendingPathComponent("calibrations.json"))
        XCTAssertEqual(store.load(), [])
        let g = ScaleMeasurement.Geometry(cameraId: "0", zoomRatio: 2, focusDiopters: 10, width: 4000, height: 3000)
        let gNoFocus = ScaleMeasurement.Geometry(cameraId: "0", zoomRatio: 2, focusDiopters: nil, width: 4000, height: 3000)
        let a = ScaleMeasurement.Calibration(geometry: g, umPerPx: 1.5, umPerPxU: 0.01, targetPitchUm: 1000, graduations: 12, createdEpochMs: 1)
        let b = ScaleMeasurement.Calibration(geometry: gNoFocus, umPerPx: 1.6, umPerPxU: 0.02, targetPitchUm: 100, graduations: 9, createdEpochMs: 2)
        try store.add(a)
        try store.add(b)
        XCTAssertEqual(store.load(), [a, b])
        XCTAssertEqual(store.applicable(to: g), a)
        let a2 = ScaleMeasurement.Calibration(geometry: g, umPerPx: 1.51, umPerPxU: 0.01, targetPitchUm: 1000, graduations: 12, createdEpochMs: 3)
        try store.add(a2)
        XCTAssertEqual(store.load(), [b, a2])
        try store.delete(b)
        XCTAssertEqual(store.load(), [a2])
        try Data("not json".utf8).write(to: store.file)
        XCTAssertEqual(store.load(), [])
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
}
