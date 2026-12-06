import Foundation

/// Analysis tools offered on a Microscope result. Mirrors android/.../AnalysisTools.kt.
enum AnalysisTool: CaseIterable, Hashable {
    case calibrate, measure, count, angle

    /// Tools offered on a result: scale, length and counting for the Microscope; angles on the sky for the Telescope.
    static func available(_ instrument: Instrument) -> [AnalysisTool] { instrument == .microscope ? [.calibrate, .measure, .count] : [.angle] }

    var title: String {
        switch self {
        case .calibrate: return "Calibrate scale"
        case .measure: return "Measure length"
        case .count: return "Count objects"
        case .angle: return "Measure angle"
        }
    }

    var systemImage: String {
        switch self {
        case .calibrate: return "ruler"
        case .measure: return "arrow.left.and.right"
        case .count: return "circle.grid.cross"
        case .angle: return "angle"
        }
    }
}

/// Known-pitch targets the user can photograph. Pitch tolerance assumed 1 % (typical printed ruler or stage micrometer).
enum AnalysisTargets {
    static let all: [(Double, String)] = [(1000, "1 mm ruler"), (100, "0.1 mm scale"), (10, "10 µm micrometer")]
    static let relativeTolerance = 0.01
    static let pointUncertaintyPx = 0.5

    /// Why no calibrated value is shown for this image, in plain language.
    static func calibrationReason(_ geometry: ScaleMeasurement.Geometry?, _ store: CalibrationStore) -> String {
        guard let geometry else { return "This capture did not report its camera geometry, so no scale can be applied." }
        let all = store.load()
        guard let latest = all.max(by: { $0.createdEpochMs < $1.createdEpochMs }) else {
            return "No scale calibration yet. Photograph a ruler or stage micrometer at the same zoom and focus, then use Calibrate scale."
        }
        let nearest = all.filter { $0.geometry.cameraId == geometry.cameraId }.max { $0.createdEpochMs < $1.createdEpochMs } ?? latest
        return ScaleMeasurement.applicability(nearest, image: geometry).message + " Recalibrate at this zoom and focus to measure."
    }
}

#if os(iOS)
import SwiftUI

/// Calibrate a scale from an imaged ruler or stage micrometer, or measure a calibrated length, on the grey working
/// image of a result. Values are shown only when a calibration made at the same camera, zoom, focus and image size
/// applies (Gate R7-03). Mirrors AnalysisScreen in android/.../AnalysisTools.kt.
struct AnalysisScreen: View {
    let tool: AnalysisTool
    let accent: Color
    let image: AnalysisImage
    let geometry: ScaleMeasurement.Geometry?
    let calibrations: CalibrationStore
    var intrinsics: Intrinsics.Pinhole? = nil
    @Environment(\.colorScheme) private var scheme
    @State private var a = CGPoint.zero
    @State private var b = CGPoint.zero
    @State private var placed = false
    @State private var selected = 1
    @State private var dragStart: CGPoint?
    @State private var target = AnalysisTargets.all[0].0
    @State private var scale: MeasurementBridge.Scale?
    @State private var busy = false
    @State private var note = ""
    @State private var version = 0

    private var cgImage: CGImage? { ResultProcessor.grayImage(image.pixels, width: image.width, height: image.height) }
    private var applicable: ScaleMeasurement.Calibration? {
        _ = version
        return geometry.flatMap { calibrations.applicable(to: $0) }
    }

    private func clamp(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 0), CGFloat(image.width - 1)), y: min(max(p.y, 0), CGFloat(image.height - 1)))
    }

    private func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        if selected == 0 { a = clamp(CGPoint(x: a.x + dx, y: a.y + dy)) } else { b = clamp(CGPoint(x: b.x + dx, y: b.y + dy)) }
        scale = nil
    }

    private func nearest(_ p: CGPoint) -> Int { hypot(p.x - a.x, p.y - a.y) <= hypot(p.x - b.x, p.y - b.y) ? 0 : 1 }

    private static func f1(_ v: Double) -> String { String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), v) }

    var body: some View {
        let colors = BrandColors.resolve(scheme)
        let lengthPx = Double(hypot(b.x - a.x, b.y - a.y))
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    imageView
                    HStack(spacing: 8) {
                        InstrumentSegments(options: [(0, "End A"), (1, "End B")], selection: $selected, accent: accent)
                        RoundIconButton(systemImage: "arrow.left", label: "Move selected end left") { nudge(-1, 0) }
                        RoundIconButton(systemImage: "arrow.up", label: "Move selected end up") { nudge(0, -1) }
                        RoundIconButton(systemImage: "arrow.down", label: "Move selected end down") { nudge(0, 1) }
                        RoundIconButton(systemImage: "arrow.right", label: "Move selected end right") { nudge(1, 0) }
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    GlassPanel(corner: 18) {
                        VStack(alignment: .leading, spacing: 8) {
                            switch tool {
                            case .calibrate: calibratePanel(colors, lengthPx)
                            case .measure, .count: measurePanel(colors, lengthPx)
                            case .angle: anglePanel(colors, lengthPx)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 12)
            }
            if tool == .calibrate { calibrateButtons }
        }
        .onAppear {
            guard !placed else { return }
            placed = true
            a = CGPoint(x: CGFloat(image.width) * 0.25, y: CGFloat(image.height) * 0.5)
            b = CGPoint(x: CGFloat(image.width) * 0.75, y: CGFloat(image.height) * 0.5)
        }
    }

    private var imageView: some View {
        GeometryReader { proxy in
            let sx = proxy.size.width / CGFloat(image.width), sy = proxy.size.height / CGFloat(image.height)
            let pa = CGPoint(x: a.x * sx, y: a.y * sy), pb = CGPoint(x: b.x * sx, y: b.y * sy)
            ZStack(alignment: .bottomLeading) {
                Color.black
                if let cgImage { Image(decorative: cgImage, scale: 1).resizable().interpolation(.none) }
                Canvas { ctx, _ in
                    var line = Path()
                    line.move(to: pa); line.addLine(to: pb)
                    ctx.stroke(line, with: .color(.black.opacity(0.6)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    ctx.stroke(line, with: .color(accent), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    for (i, p) in [pa, pb].enumerated() {
                        let ring = Path(ellipseIn: CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20))
                        ctx.stroke(ring, with: .color(.black.opacity(0.6)), lineWidth: 4)
                        ctx.stroke(ring, with: .color(i == selected ? .white : accent), lineWidth: 2)
                    }
                }
                if let cal = applicable {
                    let bar = MeasurementBridge.scaleBar(umPerPx: cal.umPerPx, imageWidth: image.width)
                    if bar.status == EngineBridge.ok {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(ScaleMeasurement.formatBar(um: bar.lengthUm)).font(.caption.weight(.semibold)).foregroundColor(.white)
                                .shadow(color: .black, radius: 2)
                            Rectangle().fill(Color.white).frame(width: CGFloat(bar.lengthPx) * sx, height: 4)
                                .overlay(Rectangle().stroke(Color.black.opacity(0.7), lineWidth: 1))
                        }
                        .padding(12)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Scale bar \(ScaleMeasurement.formatBar(um: bar.lengthUm))")
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let start = CGPoint(x: g.startLocation.x / sx, y: g.startLocation.y / sy)
                if dragStart == nil {
                    selected = nearest(start)
                    dragStart = selected == 0 ? a : b
                }
                guard let origin = dragStart, hypot(g.translation.width, g.translation.height) > 2 else { return }
                let moved = clamp(CGPoint(x: origin.x + g.translation.width / sx, y: origin.y + g.translation.height / sy))
                if selected == 0 { a = moved } else { b = moved }
                scale = nil
            }.onEnded { _ in dragStart = nil })
        }
        .aspectRatio(CGFloat(image.width) / CGFloat(image.height), contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(accent.opacity(0.5), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Grey working image with a measuring line from \(Self.f1(Double(a.x))), \(Self.f1(Double(a.y))) to "
            + "\(Self.f1(Double(b.x))), \(Self.f1(Double(b.y))) pixels. Drag the ends, or use the move buttons below.")
    }

    @ViewBuilder private func calibratePanel(_ colors: BrandColors, _ lengthPx: Double) -> some View {
        Text("Photograph a ruler or stage micrometer at the zoom and focus you will measure with. Draw the line across at least 5 graduations.")
            .font(.subheadline).foregroundColor(colors.text).fixedSize(horizontal: false, vertical: true)
        InstrumentSegments(options: AnalysisTargets.all, selection: Binding(get: { target }, set: { target = $0; scale = nil }), accent: accent)
        Text(calibrationText(lengthPx)).font(.subheadline.weight(.medium)).foregroundColor(colors.text).fixedSize(horizontal: false, vertical: true)
        if geometry?.focusDiopters == nil {
            Text(geometry == nil ? "This capture did not report its camera geometry, so a calibration cannot be tied to it."
                 : "This camera did not report a steady focus position for this capture, so a calibration cannot be tied to it.")
                .font(.caption).foregroundColor(colors.secondaryText).fixedSize(horizontal: false, vertical: true)
        }
        Text("Assumes the target's pitch is accurate to 1 %. Uncertainty is statistical (k=2) and does not yet include lens distortion. Unvalidated until checked on this phone.")
            .font(.caption).foregroundColor(colors.secondaryText).fixedSize(horizontal: false, vertical: true)
        if !note.isEmpty { Text(note).font(.caption).foregroundColor(colors.text) }
    }

    private func calibrationText(_ lengthPx: Double) -> String {
        guard let s = scale else { return "Line \(Self.f1(lengthPx)) px. Tap Measure scale." }
        if s.status == EngineBridge.ok {
            let corrected = abs(s.angleCorrectionDeg) >= 1 ? " (line corrected by \(Self.f1(s.angleCorrectionDeg))°)" : ""
            return "1 px = \(ScaleMeasurement.formatLength(um: s.umPerPx, standardUncertaintyUm: s.umPerPxU)) from \(s.graduations) graduations\(corrected)."
        }
        if s.status == EngineBridge.ambiguous {
            return "No regular graduations found along the line. Draw it across at least 5 evenly spaced graduations."
        }
        return "The line must be 32 to 4096 px long and inside the image."
    }

    @ViewBuilder private func measurePanel(_ colors: BrandColors, _ lengthPx: Double) -> some View {
        if let cal = applicable {
            let m = MeasurementBridge.measure(umPerPx: cal.umPerPx, umPerPxU: cal.umPerPxU, x0: Double(a.x), y0: Double(a.y), x1: Double(b.x),
                                              y1: Double(b.y), pointUPx: AnalysisTargets.pointUncertaintyPx)
            Text(m.status == EngineBridge.ok ? ScaleMeasurement.formatLength(um: m.lengthUm, standardUncertaintyUm: m.lengthUUm) : "Measurement unavailable.")
                .font(.headline).foregroundColor(colors.text)
            Text("\(Self.f1(lengthPx)) px · end placement ±\(Self.f1(AnalysisTargets.pointUncertaintyPx)) px · calibrated at this zoom and focus. Unvalidated until checked on this phone.")
                .font(.caption).foregroundColor(colors.secondaryText).fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Line \(Self.f1(lengthPx)) px. No calibrated length.").font(.subheadline.weight(.medium)).foregroundColor(colors.text)
            Text(AnalysisTargets.calibrationReason(geometry, calibrations)).font(.caption).foregroundColor(colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func anglePanel(_ colors: BrandColors, _ lengthPx: Double) -> some View {
        if let k = intrinsics {
            let m = StarStackBridge.angle(k, x0: Double(a.x), y0: Double(a.y), x1: Double(b.x), y1: Double(b.y), pointUPx: AnalysisTargets.pointUncertaintyPx)
            Text(m.status == EngineBridge.ok ? Intrinsics.formatAngle(degrees: m.degrees, standardUncertaintyDeg: m.uncertaintyDegrees) : "Angle unavailable.")
                .font(.headline).foregroundColor(colors.text)
            Text("Angle on the sky between the two ends. Uses the lens field of view the phone reports, assumes no lens distortion and a 3 % focal uncertainty. Unvalidated until checked on this phone against a known separation.")
                .font(.caption).foregroundColor(colors.secondaryText).fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Line \(Self.f1(lengthPx)) px. No angle.").font(.subheadline.weight(.medium)).foregroundColor(colors.text)
            Text("This capture did not report the lens field of view, so angles cannot be worked out.").font(.caption).foregroundColor(colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var calibrateButtons: some View {
        let canSave = scale?.status == EngineBridge.ok && geometry?.focusDiopters != nil
        return HStack(spacing: 10) {
            Button {
                busy = true; note = ""
                let pixels = image.pixels, w = image.width, h = image.height, pitch = target
                let segment = [Double(a.x), Double(a.y), Double(b.x), Double(b.y)]
                DispatchQueue.global(qos: .userInitiated).async {
                    let result = MeasurementBridge.calibrate(pixels: pixels, width: w, height: h, segment: segment, pitchUm: pitch,
                                                             pitchUUm: pitch * AnalysisTargets.relativeTolerance)
                    DispatchQueue.main.async { scale = result; busy = false }
                }
            } label: { Text(busy ? "Measuring…" : "Measure scale").frame(maxWidth: .infinity, minHeight: 52) }
                .buttonStyle(.bordered).tint(BrandColors.resolve(scheme).text).disabled(busy)
            Button {
                guard let g = geometry, let r = scale else { return }
                let store = calibrations, pitch = target
                let c = ScaleMeasurement.Calibration(geometry: g, umPerPx: r.umPerPx, umPerPxU: r.umPerPxU, targetPitchUm: pitch,
                                                     graduations: r.graduations, createdEpochMs: Int64(Date().timeIntervalSince1970 * 1000))
                DispatchQueue.global(qos: .userInitiated).async {
                    let ok = (try? store.add(c)) != nil
                    DispatchQueue.main.async {
                        note = ok ? "Calibration saved for this camera, zoom and focus." : "Storage failed. The calibration was not saved."
                        version += 1
                    }
                }
            } label: { Text("Save calibration").font(.headline).frame(maxWidth: .infinity, minHeight: 52) }
                .buttonStyle(.borderedProminent).tint(accent).disabled(!canSave).layoutPriority(1)
        }
        .padding(16)
    }
}

/// B22: count resolved objects on the grey working image with the shared engine. Markers show what was counted, what
/// may be touching objects, and what was left out (too small, or cut by the edge). The engine abstains when objects do
/// not separate from the background. Counting is of image regions, not identification (Gate R7-05).
struct CountScreen: View {
    let accent: Color
    let image: AnalysisImage
    let geometry: ScaleMeasurement.Geometry?
    let calibrations: CalibrationStore
    @Environment(\.colorScheme) private var scheme
    @State private var polarity = CountingBridge.polarityAuto
    @State private var count: CountingBridge.Count?
    @State private var busy = false

    private var applicable: ScaleMeasurement.Calibration? { geometry.flatMap { calibrations.applicable(to: $0) } }
    private var cgImage: CGImage? { ResultProcessor.grayImage(image.pixels, width: image.width, height: image.height) }

    private func run(_ p: UInt32) {
        busy = true
        let pixels = image.pixels, w = image.width, h = image.height
        DispatchQueue.global(qos: .userInitiated).async {
            let result = CountingBridge.count(pixels: pixels, width: w, height: h, polarity: p)
            DispatchQueue.main.async {
                if p == polarity { count = result }
                busy = false
            }
        }
    }

    var body: some View {
        let colors = BrandColors.resolve(scheme)
        let ok = count?.status == EngineBridge.ok
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ZStack {
                    Color.black
                    if let cgImage { Image(decorative: cgImage, scale: 1).resizable().interpolation(.none) }
                    if let c = count, ok {
                        Canvas { ctx, size in
                            let sx = size.width / CGFloat(image.width), sy = size.height / CGFloat(image.height)
                            for o in c.objects {
                                let p = CGPoint(x: CGFloat(o.cx) * sx, y: CGFloat(o.cy) * sy)
                                if o.flags & CountingBridge.counted != 0 {
                                    let r = CGFloat(min(max((Double(o.areaPx) / Double.pi).squareRoot() * Double(sx), 4), 60) + 3)
                                    let ring = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
                                    let tint = o.flags & CountingBridge.clump != 0 ? Color(brandHex: 0xF59E0B) : accent
                                    ctx.stroke(ring, with: .color(.black.opacity(0.6)), lineWidth: 3)
                                    ctx.stroke(ring, with: .color(tint), lineWidth: 1.5)
                                } else {
                                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)), with: .color(.gray))
                                }
                            }
                        }
                    }
                }
                .aspectRatio(CGFloat(image.width) / CGFloat(image.height), contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(accent.opacity(0.5), lineWidth: 1))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ok ? "Grey working image with \(count?.objects.count ?? 0) markers: rings for counted objects, amber rings for possible "
                                    + "touching objects, small grey dots for objects left out" : "Grey working image, no count markers")
                InstrumentSegments(options: [(CountingBridge.polarityAuto, "Auto"), (CountingBridge.polarityDark, "Dark objects"),
                                             (CountingBridge.polarityBright, "Bright objects")],
                                   selection: Binding(get: { polarity }, set: { if !busy { polarity = $0; run($0) } }), accent: accent)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                GlassPanel(corner: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        if busy || count == nil {
                            Text("Counting on device…").font(.headline).foregroundColor(colors.text)
                        } else if let c = count {
                            Text(CountingBridge.summary(status: c.status, countLow: c.countLow, countHigh: c.countHigh, clumps: c.clumps,
                                                        unresolved: c.unresolved, edge: c.edge, medianAreaPx: c.medianAreaPx,
                                                        umPerPx: applicable?.umPerPx))
                                .font(.headline).foregroundColor(colors.text).fixedSize(horizontal: false, vertical: true)
                            if ok && c.objectsTotal > c.objects.count {
                                Text("Showing \(c.objects.count) of \(c.objectsTotal) markers.").font(.caption).foregroundColor(colors.secondaryText)
                            }
                        }
                        if applicable == nil {
                            Text("Sizes are shown only when a scale calibration applies to this image.").font(.caption).foregroundColor(colors.secondaryText)
                        }
                        Text("Counts separated image regions; it does not identify what they are. Not for medical or diagnostic use. Unvalidated until checked on this phone.")
                            .font(.caption).foregroundColor(colors.secondaryText).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 12)
        }
        .onAppear { if count == nil { run(polarity) } }
    }
}
#endif
