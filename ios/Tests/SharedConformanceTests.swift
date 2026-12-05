import CryptoKit
import Foundation
import XCTest
@testable import MicroAstraFoundation

/// Runs the cases in shared/conformance/*.json, which Android's SharedConformanceTest also runs,
/// so the two native apps cannot silently disagree. Pure logic and synthetic engine data only.
final class SharedConformanceTests: XCTestCase {
    private static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("shared/conformance")

    private func load(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: Self.directory.appendingPathComponent(name))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func text(_ parts: Any?) -> String {
        ((parts as? [[Any]]) ?? []).map { String(repeating: $0[0] as! String, count: $0[1] as! Int) }.joined()
    }

    private func double(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

    func testInstrumentFormat() throws {
        let f = try XCTUnwrap(try load("app_logic.json")["instrument_format"] as? [String: [[Any]]])
        for c in f["zoom"]! { XCTAssertEqual(InstrumentFormat.zoom(double(c[0])!), c[1] as? String) }
        for c in f["percent"]! { XCTAssertEqual(InstrumentFormat.percent(double(c[0])!), c[1] as? String) }
        for c in f["iso"]! { XCTAssertEqual(InstrumentFormat.iso(double(c[0])!), c[1] as? String) }
        for c in f["exposure_ns"]! { XCTAssertEqual(InstrumentFormat.exposure(ns: double(c[0])!), c[1] as? String) }
        for c in f["bytes"]! { XCTAssertEqual(InstrumentFormat.bytes((c[0] as! NSNumber).intValue), c[1] as? String) }
    }

    func testNativeBufferRequiredBytes() throws {
        for c in try XCTUnwrap(try load("app_logic.json")["native_buffer_required_bytes"] as? [[String: Any]]) {
            let a = c["args"] as! [Int]
            let expected = (c["expected"] as? NSNumber)?.intValue
            XCTAssertEqual(NativeBufferContract.requiredBytes(width: a[0], height: a[1], rowStride: a[2], pixelStride: a[3], sampleBytes: a[4]), expected, "\(a)")
        }
    }

    func testCaptureLayout() throws {
        let f = try XCTUnwrap(try load("app_logic.json")["capture_layout"] as? [String: Any])
        for c in f["mode"] as! [[Any]] {
            let mode = CaptureLayout.mode(active: c[0] as! Bool, starting: c[1] as! Bool)
            XCTAssertEqual(mode == .camera ? "camera" : "browse", c[2] as? String)
        }
        for c in f["layout"] as! [[String: Any]] {
            let available = double(c["available"])!, banner = double(c["banner"])!
            XCTAssertEqual(CaptureLayout.previewHeight(available: available, banner: banner), double(c["preview"])!, accuracy: 1e-9)
            XCTAssertEqual(CaptureLayout.fitsWithoutScrolling(available: available, banner: banner), c["fits"] as? Bool)
        }
    }

    func testDisplayModels() throws {
        let f = try load("app_logic.json")
        for c in f["telescope_display"] as! [[String: Any]] {
            var d: TelescopeDisplay? = .initial
            for step in c["steps"] as! [[Any]] {
                d = step[0] as! String == "pan" ? d?.pan(double(step[1])!, double(step[2])!) : d?.zoomBy(double(step[1])!)
            }
            let e = (c["expected"] as! [NSNumber]).map(\.doubleValue)
            XCTAssertEqual(d, TelescopeDisplay(zoom: e[0], x: e[1], y: e[2]))
        }
        for c in f["microscope_display"] as! [[String: Any]] {
            var d: MicroscopeDisplay? = .initial
            for step in c["steps"] as! [[Any]] {
                d = step[0] as! String == "zoomBy" ? d?.zoomBy(double(step[1])!) : d?.contrastBy(double(step[1])!)
            }
            let e = (c["expected"] as! [NSNumber]).map(\.doubleValue)
            XCTAssertEqual(d, MicroscopeDisplay(zoom: e[0], contrast: e[1]))
        }
    }

    func testCapturePlanReview() throws {
        let f = try XCTUnwrap(try load("app_logic.json")["capture_plan"] as? [String: Any])
        let base = f["base_profile"] as! [String: Any]
        func range(_ v: Any?) -> NumericRange? { (v as? [NSNumber]).flatMap { NumericRange(min: $0[0].doubleValue, max: $0[1].doubleValue) } }
        for c in f["cases"] as! [[String: Any]] {
            let p = base.merging(c["profile"] as! [String: Any]) { _, new in new }
            let profile = CameraProfile(id: p["id"] as! String, label: "Rear", jpeg: Reported(rawValue: p["jpeg"] as! String)!,
                                        raw: Reported(rawValue: p["raw"] as! String)!, burst: Reported(rawValue: p["burst"] as! String)!,
                                        focus: range(p["focus"]), focusUnit: "dioptres", iso: range(p["iso"]),
                                        exposureNs: range(p["exposure_ns"]), focalLengthsMm: [4])
            let q = c["request"] as! [String: Any]
            let request = CaptureRequestPlan(cameraId: q["camera_id"] as! String, preferRaw: q["prefer_raw"] as? Bool ?? false,
                                             frames: (q["frames"] as? NSNumber)?.intValue ?? 1, focus: double(q["focus"]),
                                             iso: double(q["iso"]), exposureNs: double(q["exposure_ns"]))
            let review = AdvancedCapturePlan.review(profile, request)
            let e = c["expected"] as! [String: Any]
            XCTAssertEqual(review.format?.rawValue, e["format"] as? String, c["name"] as! String)
            XCTAssertEqual(review.issues, e["issues"] as! [String], c["name"] as! String)
            XCTAssertEqual(review.notes, e["notes"] as! [String], c["name"] as! String)
        }
    }

    func testMicroscopyMissingEvidence() throws {
        let operations: [String: MicroscopyOperation] = [
            "FOCUS_STACK": .focusStack, "MACRO_RECONSTRUCTION": .macroReconstruction, "OPTICAL_CORRECTION": .opticalCorrection,
            "EXTENDED_DEPTH": .extendedDepth, "SCALE_BAR": .scaleBar, "MEASUREMENT": .measurement,
            "STRUCTURE_ANALYSIS": .structureAnalysis, "CELL_COUNT": .cellCount, "MICROSTRUCTURE_3D": .microstructure3D]
        XCTAssertEqual(operations.count, MicroscopyOperation.allCases.count)
        for c in try XCTUnwrap(try load("app_logic.json")["microscopy_missing"] as? [[String: Any]]) {
            let present = Set(c["present"] as! [String])
            func state(_ key: String) -> EvidenceState { present.contains(key) ? .presentUnverified : .notAvailable }
            let evidence = MicroscopyEvidence(original: state("original"), geometry: state("geometry"), focus: state("focus"),
                                              scaleReference: state("scaleReference"), uncertainty: state("uncertainty"),
                                              resolvedStructures: state("resolvedStructures"), multipleViews: state("multipleViews"))
            let op = try XCTUnwrap(operations[c["operation"] as! String])
            XCTAssertEqual(MicroscopyReadiness.missing(op, evidence), c["expected"] as! [String])
        }
    }

    func testNoteBounding() throws {
        let f = try XCTUnwrap(try load("app_logic.json")["note_bounding"] as? [String: Any])
        XCTAssertEqual(f["max_utf16_units"] as? Int, LaboratoryRecord.maxNoteUnits)
        XCTAssertEqual(MicroscopyNote.maxLength, LaboratoryRecord.maxNoteUnits)
        for c in f["cases"] as! [[String: Any]] {
            let input = text(c["input"]), expected = text(c["expected"])
            XCTAssertEqual(LaboratoryRecord.boundedNote(input), expected, c["name"] as! String)
            XCTAssertEqual(MicroscopyNote.bounded(input), expected, c["name"] as! String)
        }
    }

    func testLaboratoryHistoryAndReport() throws {
        let f = try XCTUnwrap(try load("app_logic.json")["laboratory"] as? [String: Any])
        func observation(_ c: [String: Any]) -> Observation {
            Observation(id: UUID(uuidString: c["id"] as! String)!, instrument: Instrument(rawValue: c["instrument"] as! String)!,
                        createdMillis: (c["created_millis"] as! NSNumber).int64Value, url: URL(fileURLWithPath: "/unused"))
        }
        let items = (f["items"] as! [[String: Any]]).map(observation)
        let filters: [String: LaboratoryFilter] = ["ALL": .all, "MICROSCOPE": .microscope, "TELESCOPE": .telescope]
        for (key, ids) in f["history"] as! [String: [String]] {
            let got = LaboratoryRecord.history(items, filter: filters[key]!).map { $0.id.uuidString.lowercased() }
            XCTAssertEqual(got, ids, key)
        }
        let r = f["report"] as! [String: Any]
        XCTAssertEqual(LaboratoryRecord.report(observation(r), note: r["note"] as! String), r["expected"] as? String)
    }

    func testAstronomyPlanning() throws {
        let targets: [String: AstronomyTarget] = ["MOON": .moon, "STAR_FIELD": .starField, "SATURN_RINGS": .saturnRings,
                                                  "GALAXY": .galaxy, "SOLAR": .solar, "UNKNOWN": .unknown]
        XCTAssertEqual(targets.count, AstronomyTarget.allCases.count)
        let f = try XCTUnwrap(try load("app_logic.json")["astronomy"] as? [String: Any])
        for name in f["eligible_when_acknowledged"] as! [String] {
            XCTAssertEqual(AstronomyPlan(target: targets[name]!, acknowledged: true)?.eligibleForPlanning, true, name)
            XCTAssertEqual(AstronomyPlan(target: targets[name]!, acknowledged: false)?.eligibleForPlanning, false, name)
        }
        for name in f["not_eligible"] as! [String] {
            XCTAssertEqual(AstronomyPlan(target: targets[name]!, acknowledged: true)?.eligibleForPlanning, false, name)
        }
        for (name, text) in f["limitations"] as! [String: String] {
            XCTAssertEqual(AstronomyPlan(target: targets[name]!)?.limitations, text, name)
        }
    }

    /// Safety restrictions stay in force on both platforms until the B15 ledger authorises them.
    func testRestrictionsMatchAcrossPlatforms() throws {
        let f = try XCTUnwrap(try load("app_logic.json")["restricted"] as? [String: Any])
        XCTAssertEqual(MicroscopyOperation.allCases.count, f["microscopy_operations"] as? Int)
        XCTAssertEqual(AstronomyOperation.allCases.count, f["astronomy_operations"] as? Int)
        XCTAssertEqual(ScientificOutput.allCases.count, f["scientific_outputs"] as? Int)
        XCTAssertEqual(ImageOrigin.allCases.count, f["image_origins"] as? Int)
        XCTAssertEqual(TelescopeSafety.liveAvailable, f["telescope_live_available"] as? Bool)
        XCTAssertTrue(MicroscopyOperation.allCases.allSatisfy { !MicroscopyReadiness.available($0) })
        XCTAssertTrue(AstronomyOperation.allCases.allSatisfy { !AstronomyReadiness.available($0) })
        for output in ScientificOutput.allCases {
            XCTAssertTrue(ImageOrigin.allCases.allSatisfy { !ScientificIntegrity.outputAvailable(output, origin: $0) })
        }
    }

    /// The C++ engine, called through the Swift binding, reproduces the Python oracle's answers.
    func testEngineRegistrationFixture() throws {
        let f = try load("engine_registration.json")
        for c in f["cases"] as! [[String: Any]] {
            let name = c["name"] as! String
            let width = c["width"] as! Int, height = c["height"] as! Int, radius = c["radius"] as! Int
            let frames = (c["frames_hex"] as! [String]).map { hex -> [UInt8] in
                var bytes: [UInt8] = []
                var index = hex.startIndex
                while index < hex.endIndex {
                    let next = hex.index(index, offsetBy: 2)
                    bytes.append(UInt8(hex[index..<next], radix: 16)!)
                    index = next
                }
                return bytes
            }
            let stack = EngineBridge.alignedStack(frames, width: width, height: height, radius: radius)
            if c["expected_status"] as! String == "OK" {
                XCTAssertEqual(stack.status, EngineBridge.ok, name)
                XCTAssertEqual(stack.shifts, c["expected_shifts"] as? [[Int]], name)
                XCTAssertEqual(stack.width, width - 2 * radius, name)
                let digest = SHA256Hex.of(stack.pixels ?? [])
                XCTAssertEqual(digest, c["expected_stack_sha256"] as? String, name)
                let shift = (c["expected_shifts"] as! [[Int]])[1]
                let pair = EngineBridge.register(reference: frames[0], moving: frames[1], width: width, height: height, radius: radius)
                XCTAssertEqual(pair, EngineBridge.Registration(status: EngineBridge.ok, dx: shift[0], dy: shift[1]), name)
            } else {
                XCTAssertEqual(stack.status, EngineBridge.ambiguous, name)
                XCTAssertNil(stack.pixels, name)
            }
        }
    }

    /// Two-level burst stack through the Swift binding matches the Python oracle.
    func testEngineBurstFixture() throws {
        let f = try load("engine_burst.json")
        for c in f["cases"] as! [[String: Any]] {
            let name = c["name"] as! String
            let width = c["width"] as! Int, height = c["height"] as! Int
            let frames = (c["frames_hex"] as! [String]).map(Self.bytes)
            let burst = EngineBridge.burstStack(frames, width: width, height: height)
            if c["expected_status"] as! String == "OK" {
                XCTAssertEqual(burst.status, EngineBridge.ok, name)
                XCTAssertEqual(burst.shifts, c["expected_shifts"] as? [[Int]], name)
                XCTAssertEqual(burst.width, c["expected_width"] as? Int, name)
                XCTAssertEqual(burst.height, c["expected_height"] as? Int, name)
                XCTAssertEqual(SHA256Hex.of(burst.pixels ?? []), c["expected_stack_sha256"] as? String, name)
            } else {
                XCTAssertEqual(burst.status, EngineBridge.ambiguous, name)
                XCTAssertNil(burst.pixels, name)
            }
        }
        XCTAssertEqual(EngineBridge.burstStack([[0, 0, 0, 0], [0, 0, 0, 0]], width: 2, height: 2).status, EngineBridge.invalidArgument)
    }

    private func float(_ value: Any?) -> Float? { (value as? NSNumber)?.floatValue }

    /// Capture path rules: modes, grey conversion, working size, lens choice, start gate, summary, provenance.
    func testCaptureLogic() throws {
        let f = try XCTUnwrap(try load("app_logic.json")["capture"] as? [String: Any])
        let modes = f["modes"] as! [String: Int]
        XCTAssertEqual(modes["single"], CaptureMode.single.frames)
        XCTAssertEqual(modes["stack"], CaptureMode.stack.frames)
        for c in f["luma"] as! [[Int]] {
            XCTAssertEqual(Gray8.luma(c[0], c[1], c[2]), c[3], "\(c)")
            XCTAssertEqual(Gray8.fromRGBA([UInt8(c[0]), UInt8(c[1]), UInt8(c[2]), 255]), [UInt8(c[3])], "\(c)")
        }
        for c in f["working_size"] as! [[Any]] {
            let got = Gray8.workingSize(c[0] as! Int, c[1] as! Int)
            let expected = c[2] as? [Int]
            XCTAssertEqual(got.map { [$0.0, $0.1] }, expected, "\(c)")
        }
        for c in f["lens_choice"] as! [[String: Any]] {
            let lenses = (c["lenses"] as! [[Any]]).map { LensInfo(id: $0[0] as! String, focalLengthMm: float($0[1])!, closestFocusMetres: float($0[2])) }
            for instrument in Instrument.allCases {
                XCTAssertEqual(LensChoice.choose(instrument, lenses)?.id, c[instrument.rawValue] as? String, "\(c)")
            }
        }
        let focus = f["focus_conversion"] as! [String: [[Any]]]
        for c in focus["diopters"]! { XCTAssertEqual(LensChoice.closestFocus(diopters: float(c[0])), float(c[1]), "\(c)") }
        for c in focus["millimetres"]! { XCTAssertEqual(LensChoice.closestFocus(millimetres: float(c[0])), float(c[1]), "\(c)") }
        for c in f["start_gate"] as! [[Any]] {
            let instrument = Instrument(rawValue: c[0] as! String)!
            XCTAssertEqual(CameraStartGate.canStart(instrument, sunConfirmed: c[1] as! Bool, buildEnabled: c[2] as! Bool,
                                                    permissionGranted: c[3] as! Bool, foreground: c[4] as! Bool), c[5] as! Bool, "\(c)")
            XCTAssertEqual(CameraStartGate.needsSunCheck(instrument), instrument == .telescope)
        }
        for c in f["largest_shift"] as! [[Any]] {
            XCTAssertEqual(StackSummary.formatShift(StackSummary.largestShift(c[0] as! [[Int]])), c[1] as? String, "\(c)")
        }
        XCTAssertEqual(sha256Hex(Data("x".utf8)), f["sha256_of_x"] as? String)
        for c in f["provenance"] as! [[String: Any]] {
            let i = c["input"] as! [String: Any]
            let input = ProvenanceInput(
                instrument: Instrument(rawValue: i["instrument"] as! String)!, createdMillis: (i["created_ms"] as! NSNumber).int64Value,
                platform: i["platform"] as! String, mode: CaptureMode(rawValue: i["mode"] as! String)!, lens: i["lens"] as! String,
                framesRequested: i["frames_requested"] as! Int,
                originals: (i["originals"] as! [[Any]]).map { (bytes: $0[0] as! Int, sha256: $0[1] as! String) },
                engineAbi: i["engine_abi"] as? Int, engineStatus: i["engine_status"] as? String,
                workingWidth: i["working_width"] as? Int, workingHeight: i["working_height"] as? Int,
                shifts: i["shifts"] as? [[Int]], failedFrame: i["failed_frame"] as? Int,
                resultWidth: i["result_width"] as? Int, resultHeight: i["result_height"] as? Int)
            let json = Provenance.json(input)
            XCTAssertEqual(json, c["expected"] as? String)
            XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(json.utf8)))
        }
    }

    private static func bytes(_ hex: String) -> [UInt8] {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        return bytes
    }
}

private enum SHA256Hex {
    static func of(_ bytes: [UInt8]) -> String { SHA256.hash(data: Data(bytes)).map { String(format: "%02x", $0) }.joined() }
}
