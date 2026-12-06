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
        /// B20: grey image the analysis tools work on (the stacked result, or the single photo's working copy).
        public let analysis: AnalysisImage?
        /// B20: geometry of `analysis`, for binding scale calibrations; nil when the camera did not report it.
        public let geometry: ScaleMeasurement.Geometry?
        /// B23: pinhole intrinsics of `analysis` from the reported field of view; nil when unknown (no angles then).
        public let intrinsics: Intrinsics.Pinhole?
        /// B23: per-frame star alignment, for the result screen.
        public let stars: StarStackBridge.Result?
        /// B26: per-frame sharpness and selection of a lucky stack, for the result screen.
        public let lucky: LuckyBridge.Result?
        public var stacked: Bool { resultPNG != nil }

        public init(instrument: Instrument, mode: CaptureMode, originals: [Data], display: CGImage?, resultPNG: Data?, shifts: [[Int]]?,
                    provenance: ProvenanceInput, message: String, analysis: AnalysisImage? = nil, geometry: ScaleMeasurement.Geometry? = nil,
                    intrinsics: Intrinsics.Pinhole? = nil, stars: StarStackBridge.Result? = nil, lucky: LuckyBridge.Result? = nil) {
            self.instrument = instrument
            self.mode = mode
            self.originals = originals
            self.display = display
            self.resultPNG = resultPNG
            self.shifts = shifts
            self.provenance = provenance
            self.message = message
            self.analysis = analysis
            self.geometry = geometry
            self.intrinsics = intrinsics
            self.stars = stars
            self.lucky = lucky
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
                               capture: CaptureGeometry? = nil, progress: (String) -> Void = { _ in }) -> Outcome {
        let originals = frames.map { (bytes: $0.count, sha256: sha256Hex($0)) }
        func provenance(_ status: String?, _ w: Int?, _ h: Int?, _ shifts: [[Int]]?, _ failed: Int?, _ rw: Int?, _ rh: Int?) -> ProvenanceInput {
            ProvenanceInput(instrument: instrument, createdMillis: now, platform: "ios", mode: mode, lens: lens, framesRequested: mode.frames,
                            originals: originals, engineAbi: status == nil ? nil : Int(EngineBridge.abiVersion), engineStatus: status,
                            workingWidth: w, workingHeight: h, shifts: shifts, failedFrame: failed, resultWidth: rw, resultHeight: rh,
                            geometry: capture)
        }
        if frames.count < 2 {
            progress("Preparing photo")
            let display = frames.first.flatMap { decodeUpright($0, maxSide: 2048) }
            let analysis = frames.first.flatMap { decodeUpright($0, maxSide: Gray8.maxSide) }.flatMap { image in
                gray(image).map { AnalysisImage(pixels: $0, width: image.width, height: image.height) }
            }
            return Outcome(instrument: instrument, mode: mode, originals: frames, display: display, resultPNG: nil, shifts: nil,
                           provenance: provenance(nil, nil, nil, nil, nil, nil, nil),
                           message: display == nil ? "The photo could not be displayed, but the original is kept as captured." : "Single photo. Nothing was stacked.",
                           analysis: analysis, geometry: analysis.flatMap { a in capture?.at(width: a.width, height: a.height) },
                           intrinsics: analysis.flatMap { a in capture?.intrinsics(width: a.width, height: a.height) })
        }
        if mode == .lucky {
            return lucky(instrument: instrument, mode: mode, frames: frames, capture: capture, provenance: provenance, progress: progress)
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
        if mode == .stars {
            return stars(instrument: instrument, mode: mode, frames: frames, display: display, grays: grays, width: first.width, height: first.height,
                         capture: capture, provenance: provenance, progress: progress)
        }
        if mode == .focus {
            return focus(instrument: instrument, mode: mode, frames: frames, display: display, grays: grays, width: first.width, height: first.height,
                         provenance: provenance, progress: progress)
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
                       message: "Stacked \(frames.count) frames on this device. Grey working copy, \(burst.width) × \(burst.height) px.",
                       analysis: AnalysisImage(pixels: pixels, width: burst.width, height: burst.height),
                       geometry: capture?.at(width: burst.width, height: burst.height),
                       intrinsics: capture?.intrinsics(width: burst.width, height: burst.height))
    }

    /// B23: star alignment (rotation + translation) and mean stack. Same focus and zoom throughout, so geometry applies.
    private static func stars(instrument: Instrument, mode: CaptureMode, frames: [Data], display: CGImage?, grays: [[UInt8]], width: Int, height: Int,
                              capture: CaptureGeometry?, provenance: (String?, Int?, Int?, [[Int]]?, Int?, Int?, Int?) -> ProvenanceInput,
                              progress: (String) -> Void) -> Outcome {
        progress("Finding stars and aligning on device")
        let r = StarStackBridge.stack(grays, width: width, height: height)
        let status = StackSummary.statusName(r.status)
        let message = StarSummary.message(status: r.status, frames: frames.count, aligned: r.alignedCount, starsReference: r.starsReference,
                                          width: r.width, height: r.height)
        guard r.status == EngineBridge.ok, let pixels = r.pixels, let result = grayImage(pixels, width: r.width, height: r.height),
              let encoded = png(result) else {
            return Outcome(instrument: instrument, mode: mode, originals: frames, display: display, resultPNG: nil, shifts: nil,
                           provenance: provenance(status, width, height, nil, nil, nil, nil), message: message, stars: r)
        }
        let shifts = r.transforms.map { [Int($0.dx.rounded()), Int($0.dy.rounded())] }
        return Outcome(instrument: instrument, mode: mode, originals: frames, display: result, resultPNG: encoded, shifts: shifts,
                       provenance: provenance(status, width, height, shifts, nil, r.width, r.height), message: message,
                       analysis: AnalysisImage(pixels: pixels, width: r.width, height: r.height),
                       geometry: capture?.at(width: r.width, height: r.height), intrinsics: capture?.intrinsics(width: r.width, height: r.height), stars: r)
    }

    /// B26: lucky stack. Each frame is reduced to grey as it is decoded so a long burst never holds every image at once.
    /// Same focus and zoom throughout, so geometry applies.
    private static func lucky(instrument: Instrument, mode: CaptureMode, frames: [Data], capture: CaptureGeometry?,
                              provenance: (String?, Int?, Int?, [[Int]]?, Int?, Int?, Int?) -> ProvenanceInput,
                              progress: (String) -> Void) -> Outcome {
        var grays: [[UInt8]] = []
        var width = 0, height = 0
        for (i, jpeg) in frames.enumerated() {
            progress("Preparing frame \(i + 1) of \(frames.count)")
            let pixels: [UInt8]? = autoreleasepool {
                guard let image = decodeUpright(jpeg, maxSide: Gray8.maxSide), i == 0 || (image.width == width && image.height == height) else { return nil }
                width = image.width
                height = image.height
                return gray(image)
            }
            guard let pixels else { break }
            grays.append(pixels)
        }
        let display = decodeUpright(frames[0], maxSide: 2048)
        guard grays.count == frames.count, width >= LuckyBridge.minSize, height >= LuckyBridge.minSize else {
            return Outcome(instrument: instrument, mode: mode, originals: frames, display: display, resultPNG: nil, shifts: nil,
                           provenance: provenance("DECODE_FAILED", width > 0 ? width : nil, height > 0 ? height : nil, nil, nil, nil, nil),
                           message: "The frames could not be prepared for stacking. The originals are kept as captured.")
        }
        progress("Choosing the sharpest frames and stacking on device")
        let r = LuckyBridge.stack(grays, width: width, height: height)
        let status = StackSummary.statusName(r.status)
        let message = LuckySummary.message(status: r.status, frames: frames.count, selected: r.selectedCount, stacked: r.stackedCount,
                                           referenceFrame: r.referenceFrame, noiseReference: r.referenceNoise, noiseStack: r.stackNoise,
                                           width: r.width, height: r.height)
        guard r.status == EngineBridge.ok, let pixels = r.pixels, let result = grayImage(pixels, width: r.width, height: r.height),
              let encoded = png(result) else {
            return Outcome(instrument: instrument, mode: mode, originals: frames, display: display, resultPNG: nil, shifts: nil,
                           provenance: provenance(status, width, height, nil, nil, nil, nil), message: message, lucky: r)
        }
        var record = provenance(status, width, height, r.shifts, nil, r.width, r.height)
        record.lucky = LuckyRecord(keepPercent: LuckyBridge.keepPercent, referenceFrame: r.referenceFrame, framesUsed: r.framesUsed,
                                   noiseReference: r.referenceNoise, noiseStack: r.stackNoise)
        return Outcome(instrument: instrument, mode: mode, originals: frames, display: result, resultPNG: encoded, shifts: r.shifts,
                       provenance: record, message: message, analysis: AnalysisImage(pixels: pixels, width: r.width, height: r.height),
                       geometry: capture?.at(width: r.width, height: r.height), intrinsics: capture?.intrinsics(width: r.width, height: r.height),
                       lucky: r)
    }

    /// B21: focus stack of a sweep. Frames differ in focus and magnification, so the result carries no scale geometry.
    private static func focus(instrument: Instrument, mode: CaptureMode, frames: [Data], display: CGImage?, grays: [[UInt8]], width: Int, height: Int,
                              provenance: (String?, Int?, Int?, [[Int]]?, Int?, Int?, Int?) -> ProvenanceInput,
                              progress: (String) -> Void) -> Outcome {
        progress("Aligning and focus stacking on device")
        let stack = FocusStackBridge.stack(grays, width: width, height: height)
        let status = StackSummary.statusName(stack.status)
        guard stack.status == EngineBridge.ok, let pixels = stack.pixels, let result = grayImage(pixels, width: stack.width, height: stack.height),
              let encoded = png(result) else {
            let message = stack.status == EngineBridge.ambiguous
                ? "The frames could not be aligned with confidence (too little detail, or the phone moved), so nothing was merged. The originals are kept as captured."
                : "The engine did not focus stack these frames (\(status)). The originals are kept as captured."
            return Outcome(instrument: instrument, mode: mode, originals: frames, display: display, resultPNG: nil, shifts: nil,
                           provenance: provenance(status, width, height, nil, nil, nil, nil), message: message)
        }
        let used = FocusSummary.framesUsed(stack.index ?? [], frameCount: frames.count)
        return Outcome(instrument: instrument, mode: mode, originals: frames, display: result, resultPNG: encoded, shifts: stack.shifts,
                       provenance: provenance(status, width, height, stack.shifts, nil, stack.width, stack.height),
                       message: FocusSummary.message(frames: frames.count, used: used, undeterminedFraction: stack.undeterminedFraction,
                                                     width: stack.width, height: stack.height),
                       analysis: AnalysisImage(pixels: pixels, width: stack.width, height: stack.height), geometry: nil)
    }
}

/// B20: a tightly packed GRAY8 image for the analysis tools (calibrate, measure, count).
public struct AnalysisImage {
    public let pixels: [UInt8]
    public let width: Int
    public let height: Int
    public init(pixels: [UInt8], width: Int, height: Int) { self.pixels = pixels; self.width = width; self.height = height }
}
