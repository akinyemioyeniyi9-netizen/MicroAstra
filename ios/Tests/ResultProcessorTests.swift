import CoreGraphics
import ImageIO
import XCTest
@testable import MicroAstraFoundation

/// The capture-to-result path off the camera: JPEG decode to the grey working copy, the shared C++ burst stack, PNG
/// encoding and provenance. Synthetic JPEGs only; a phone run is still needed for real captures.
final class ResultProcessorTests: XCTestCase {
    private func jpeg(width: Int, height: Int) throws -> Data {
        var state: UInt64 = 7
        let noise: [Int] = (0..<((width + 8) * (height + 8))).map { _ in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % 256)
        }
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                var sum = 0
                for j in 0..<5 { for i in 0..<5 { sum += noise[(y + j) * (width + 8) + x + i] } }
                let v = UInt8(sum / 25)
                rgba[(y * width + x) * 4] = v
                rgba[(y * width + x) * 4 + 1] = v
                rgba[(y * width + x) * 4 + 2] = v
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(rgba) as CFData))
        let image = try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                          provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let out = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(out as CFMutableData, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return out as Data
    }

    func testStackOfIdenticalFramesAlignsWithZeroShift() throws {
        let frame = try jpeg(width: 200, height: 150)
        let outcome = ResultProcessor.process(instrument: .microscope, mode: .stack, lens: "Test lens", frames: [frame, frame, frame], now: 42)
        XCTAssertTrue(outcome.stacked, outcome.message)
        XCTAssertEqual(outcome.shifts, [[0, 0], [0, 0], [0, 0]])
        XCTAssertEqual(outcome.resultPNG?.prefix(8), Data([137, 80, 78, 71, 13, 10, 26, 10]))
        XCTAssertEqual(outcome.display?.width, 200 - 2 * EngineBridge.burstBorder)
        XCTAssertEqual(outcome.display?.height, 150 - 2 * EngineBridge.burstBorder)
        let json = Provenance.json(outcome.provenance)
        XCTAssertTrue(json.contains("\"platform\":\"ios\""))
        XCTAssertTrue(json.contains("\"status\":\"OK\""))
        XCTAssertTrue(json.contains("\"working_width\":200,\"working_height\":150"))
        XCTAssertTrue(json.contains("\"result\":{\"file\":\"result.png\",\"width\":160,\"height\":110,\"pixel_format\":\"GRAY8\"}"))
        XCTAssertTrue(json.contains(sha256Hex(frame)))
    }

    func testSinglePhotoRunsNoEngine() throws {
        let frame = try jpeg(width: 120, height: 90)
        let outcome = ResultProcessor.process(instrument: .telescope, mode: .single, lens: "Test lens", frames: [frame], now: 1)
        XCTAssertFalse(outcome.stacked)
        XCTAssertNotNil(outcome.display)
        XCTAssertNil(outcome.provenance.engineStatus)
        XCTAssertTrue(Provenance.json(outcome.provenance).contains("\"engine\":null"))
    }

    func testUndecodableFramesKeepOriginalsAndStackNothing() {
        let junk = Data([255, 216, 1, 2, 3, 255, 217])
        let outcome = ResultProcessor.process(instrument: .microscope, mode: .stack, lens: "Test lens", frames: [junk, junk], now: 1)
        XCTAssertFalse(outcome.stacked)
        XCTAssertEqual(outcome.originals, [junk, junk])
        XCTAssertEqual(outcome.provenance.engineStatus, "DECODE_FAILED")
    }

    func testWorkingCopyIsCappedAtMaxSide() throws {
        let frame = try jpeg(width: 1280, height: 960)
        let image = try XCTUnwrap(ResultProcessor.decodeUpright(frame, maxSide: Gray8.maxSide))
        XCTAssertEqual(image.width, 1024)
        XCTAssertEqual(image.height, 768)
    }
}
