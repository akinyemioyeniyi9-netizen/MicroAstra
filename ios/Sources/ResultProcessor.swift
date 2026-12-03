import CoreGraphics
import Foundation
import ImageIO

/// Turns a captured burst into a reviewable result: decodes each JPEG original to the grey working copy
/// (Gray8.workingSize, EXIF orientation applied), runs the shared C++ burst stack, and encodes the stacked grey image
/// as PNG. Originals are never changed. Call off the main thread. Mirrors android/.../ResultProcessor.kt.
/// Uses ImageIO and CoreGraphics only, so it also runs in `swift test` on macOS.
public enum ResultProcessor {
    public struct Outcome {
        public let instrument: Instrument
        public let mode: CaptureMode
        public let originals: [Data]
        public let display: CGImage?
        public let resultPNG: Data?
        public let shifts: [[Int]]?
        public let provenance: ProvenanceInput
        /// Plain-language outcome for the result screen.
        public let message: String
        public var stacked: Bool { resultPNG != nil }

        public init(instrument: Instrument, mode: CaptureMode, originals: [Data], display: CGImage?, resultPNG: Data?, shifts: [[Int]]?,
                    provenance: ProvenanceInput, message: String) {
            self.instrument = instrument
            self.mode = mode
            self.originals = originals
            self.display = display
            self.resultPNG = resultPNG
            self.shifts = shifts
            self.provenance = provenance
            self.message = message
        }
    }

    /// Decodes `jpeg` upright with its longest side at most `maxSide`; nil when it cannot be decoded.
    public static func decodeUpright(_ jpeg: Data, maxSide: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxSide,
              ] as CFDictionary) else { return nil }
        guard let size = Gray8.workingSize(image.width, image.height, maxSide: maxSide) else { return image }
        if size.0 == image.width && size.1 == image.height { return image }
        guard let rgba = rgbaContext(size.0, size.1) else { return nil }
        rgba.interpolationQuality = .high
        rgba.draw(image, in: CGRect(x: 0, y: 0, width: size.0, height: size.1))
        return rgba.makeImage()
    }

    private static func rgbaContext(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
    }

    /// Grey working copy: RGBA8 in sRGB, then the shared integer BT.601 luma.
    static func gray(_ image: CGImage) -> [UInt8]? {
        guard let context = rgbaContext(image.width, image.height) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let data = context.data else { return nil }
        let bytes = [UInt8](UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: image.width * image.height * 4))
        return Gray8.fromRGBA(bytes)
    }

    static func grayImage(_ pixels: [UInt8], width: Int, height: Int) -> CGImage? {
        guard pixels.count == width * height, let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil, shouldInterpolate: false,
                       intent: .defaultIntent)
    }

    static func png(_ image: CGImage) -> Data? {
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out as CFMutableData, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }

    public static func process(instrument: Instrument, mode: CaptureMode, lens: String, frames: [Data], now: Int64,
                               progress: (String) -> Void = { _ in }) -> Outcome {
        let originals = frames.map { (bytes: $0.count, sha256: sha256Hex($0)) }
        func provenance(_ status: String?, _ w: Int?, _ h: Int?, _ shifts: [[Int]]?, _ failed: Int?, _ rw: Int?, _ rh: Int?) -> ProvenanceInput {
            ProvenanceInput(instrument: instrument, createdMillis: now, platform: "ios", mode: mode, lens: lens, framesRequested: mode.frames,
                            originals: originals, engineAbi: status == nil ? nil : Int(EngineBridge.abiVersion), engineStatus: status,
                            workingWidth: w, workingHeight: h, shifts: shifts, failedFrame: failed, resultWidth: rw, resultHeight: rh)
        }
        if frames.count < 2 {
            progress("Preparing photo")
            let display = frames.first.flatMap { decodeUpright($0, maxSide: 2048) }
            return Outcome(instrument: instrument, mode: mode, originals: frames, display: display, resultPNG: nil, shifts: nil,
                           provenance: provenance(nil, nil, nil, nil, nil, nil, nil),
                           message: display == nil ? "The photo could not be displayed, but the original is kept as captured." : "Single photo. Nothing was stacked.")
        }
        let working: [CGImage?] = frames.enumerated().map { i, jpeg in
            progress("Preparing frame \(i + 1) of \(frames.count)")
            return decodeUpright(jpeg, maxSide: Gray8.maxSide)
        }
        let firstImage = working.first ?? nil
        let display = firstImage == nil ? nil : decodeUpright(frames[0], maxSide: 2048)
        let grays: [[UInt8]] = working.compactMap { image in
            guard let image, let reference = firstImage, image.width == reference.width, image.height == reference.height else { return nil }
            return gray(image)
        }
        guard let first = firstImage, grays.count == frames.count, first.width >= EngineBridge.burstMinSize, first.height >= EngineBridge.burstMinSize else {
            return Outcome(instrument: instrument, mode: mode, originals: frames, display: display, resultPNG: nil, shifts: nil,
                           provenance: provenance("DECODE_FAILED", firstImage?.width, firstImage?.height, nil, nil, nil, nil),
                           message: "The frames could not be prepared for stacking. The originals are kept as captured.")
        }
        progress("Aligning and stacking on device")
        let burst = EngineBridge.burstStack(grays, width: first.width, height: first.height)
        let status = StackSummary.statusName(burst.status)
        guard burst.status == EngineBridge.ok, let pixels = burst.pixels, let result = grayImage(pixels, width: burst.width, height: burst.height),
              let encoded = png(result) else {
            let ambiguous = burst.status == EngineBridge.ambiguous
            let message = ambiguous
                ? "Frame \(burst.failedFrame + 1) could not be aligned with confidence (too little detail, or the phone moved more than 20 px), so nothing was stacked. The originals are kept as captured."
                : "The engine did not stack these frames (\(status)). The originals are kept as captured."
            return Outcome(instrument: instrument, mode: mode, originals: frames, display: display, resultPNG: nil, shifts: nil,
                           provenance: provenance(status, first.width, first.height, nil, ambiguous ? burst.failedFrame : nil, nil, nil), message: message)
        }
        return Outcome(instrument: instrument, mode: mode, originals: frames, display: result, resultPNG: encoded, shifts: burst.shifts,
                       provenance: provenance(status, first.width, first.height, burst.shifts, nil, burst.width, burst.height),
                       message: "Stacked \(frames.count) frames on this device. Grey working copy, \(burst.width) × \(burst.height) px.")
    }
}
