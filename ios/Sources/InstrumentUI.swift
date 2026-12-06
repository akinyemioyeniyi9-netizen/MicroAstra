#if os(iOS)
import SwiftUI
import UIKit
import ImageIO
import AVFoundation

// Instrument-grade building blocks shared by the Microscope, Telescope, Laboratory and Settings screens.
// Everything here is display chrome: it never alters originals and never presents graphics as observations.

// MARK: - Formatting

// MARK: - Thumbnails

/// Lists stored originals and decodes thumbnails off the main actor; callers apply the result on the main actor.
enum ObservationLoading {
    struct Result { let items: [Observation]; let thumbs: [UUID: UIImage]; let failed: Bool }
    static func load(_ store: ObservationStore, limit: Int, maxPixel: Int,
                     where include: @escaping @Sendable (Observation) -> Bool = { _ in true }) async -> Result {
        await Task.detached(priority: .userInitiated) { () -> Result in
            guard let items = try? store.list().filter(include) else { return Result(items: [], thumbs: [:], failed: true) }
            var thumbs: [UUID: UIImage] = [:]
            for item in items.prefix(limit) { if let img = ObservationImages.thumbnail(item.url, maxPixel: maxPixel) { thumbs[item.id] = img } }
            return Result(items: items, thumbs: thumbs, failed: false)
        }.value
    }
    static func image(_ url: URL, maxPixel: Int) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { () -> UIImage? in ObservationImages.thumbnail(url, maxPixel: maxPixel) }.value
    }
}

enum ObservationImages {
    /// Downsampled, orientation-corrected preview of a stored original (never the original itself).
    static func thumbnail(_ url: URL, maxPixel: Int) -> UIImage? {
        if ["mov", "mp4"].contains(url.pathExtension) { return videoFrame(url, maxPixel: maxPixel) }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                    kCGImageSourceCreateThumbnailWithTransform: true,
                                                                    kCGImageSourceThumbnailMaxPixelSize: maxPixel] as CFDictionary),
              cg.width <= maxPixel, cg.height <= maxPixel else { return nil }
        return UIImage(cgImage: cg)
    }

    /// B24: first frame of a saved recording, downsampled for display (the recording is never changed).
    static func videoFrame(_ url: URL, maxPixel: Int) -> UIImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        guard let cg = try? generator.copyCGImage(at: .zero, actualTime: nil) else { return nil }
        return UIImage(cgImage: cg)
    }
}

// MARK: - Chips and labels

struct StatusChip: View {
    enum Tone { case neutral, micro, cosmic, caution, restricted }
    let text: String
    var tone: Tone = .neutral
    var systemImage: String?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        let tint: Color = {
            switch tone {
            case .neutral: return colors.secondaryText
            case .micro: return colors.micro
            case .cosmic: return colors.cosmic
            case .caution: return Color(brandHex: colors.dark ? 0xFCD34D : 0x8A4C00)
            case .restricted: return colors.secondaryText
            }
        }()
        HStack(spacing: 5) {
            if let systemImage { Image(systemName: systemImage).font(.caption2.weight(.bold)) }
            else { Circle().fill(tint).frame(width: 6, height: 6) }
            Text(text).font(.caption2.weight(.semibold)).kerning(0.6).textCase(.uppercase).lineLimit(1)
        }
        // Chips are short status labels: they grow with text size up to a cap so they never break mid-word.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .foregroundColor(tone == .neutral || tone == .restricted ? colors.text.opacity(0.85) : tint)
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(Capsule().fill(tint.opacity(colors.dark ? 0.16 : 0.12)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.35), lineWidth: 0.5))
        .accessibilityElement(children: .combine)
    }
}

struct SectionLabel: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Text(text).font(.brandLabel).kerning(1.2).textCase(.uppercase)
            .foregroundColor(BrandColors.resolve(scheme).secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Safety

/// The one solar-safety notice for an instrument. High contrast, never animated, always visible.
struct SafetyBanner: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        let fg = Color(brandHex: dark ? 0xFCD34D : 0x8A4C00)
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(fg).font(.subheadline.weight(.bold))
            Text("Never point your eyes or camera at the Sun. Solar observation is excluded, and software warnings do not protect eyes or sensors.")
                .font(.footnote.weight(.medium))
                .foregroundColor(Color(brandHex: dark ? 0xFDF3C7 : 0x3D2200))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fg.opacity(dark ? 0.16 : 0.1)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(fg.opacity(0.45), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Safety. Never point your eyes or camera at the Sun. Solar observation is excluded, and software warnings do not protect eyes or sensors.")
    }
}

// MARK: - Disclosure card (progressive disclosure)

struct DetailCard<Content: View>: View {
    let title: String
    let systemImage: String
    var summary: String?
    @ViewBuilder var content: Content
    @State private var open = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.brandReduceMotion) private var reduced
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        GlassPanel(corner: 18) {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    withAnimation(reduced ? nil : .spring(response: 0.35, dampingFraction: 0.85)) { open.toggle() }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: systemImage).font(.body.weight(.semibold)).foregroundColor(colors.micro)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(colors.micro.opacity(0.12)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(.subheadline.weight(.semibold)).foregroundColor(colors.text)
                            if let summary { Text(summary).font(.caption).foregroundColor(colors.secondaryText).lineLimit(2) }
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundColor(colors.secondaryText)
                            .rotationEffect(.degrees(open ? 180 : 0))
                    }
                    .padding(14)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityValue(open ? "Expanded" : "Collapsed")
                .accessibilityHint(summary ?? "")
                if open {
                    Divider().overlay(colors.hairline)
                    VStack(alignment: .leading, spacing: 10) { content }
                        .font(.footnote)
                        .foregroundColor(colors.text)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.opacity)
                }
            }
        }
    }
}

// MARK: - Instrument dial

/// A ruler that slides under a fixed needle, like a focus or contrast ring. Drag to change; VoiceOver can
/// swipe up/down to adjust. A light haptic tick marks every step.
struct InstrumentDial: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let accent: Color
    let format: (Double) -> String
    @State private var dragStart: Double?
    @State private var lastStep = 0
    @Environment(\.colorScheme) private var scheme
    private let spacing: CGFloat = 14
    private let haptic = UISelectionFeedbackGenerator()

    private func clamp(_ v: Double) -> Double { min(range.upperBound, max(range.lowerBound, v)) }
    private func snap(_ v: Double) -> Double { clamp((v / step).rounded() * step) }

    var body: some View {
        let colors = BrandColors.resolve(scheme)
        VStack(spacing: 6) {
            HStack {
                Text(title).font(.caption.weight(.semibold)).foregroundColor(colors.secondaryText).textCase(.uppercase).kerning(0.8)
                Spacer()
                Text(format(value)).font(.system(.callout, design: .monospaced).weight(.semibold)).foregroundColor(colors.text)
                    .contentTransition(.numericText())
            }
            HStack(spacing: 8) {
            RoundIconButton(systemImage: "minus", label: "Decrease \(title.lowercased())") { value = snap(value - step) }
                .disabled(value <= range.lowerBound).opacity(value <= range.lowerBound ? 0.35 : 1)
            GeometryReader { geo in
                let mid = geo.size.width / 2
                let steps = Int(((range.upperBound - range.lowerBound) / step).rounded())
                let position = CGFloat((value - range.lowerBound) / step) * spacing
                Canvas { ctx, size in
                    for i in 0...steps {
                        let x = mid - position + CGFloat(i) * spacing
                        guard x > -2, x < size.width + 2 else { continue }
                        let major = i % 4 == 0
                        let fade = 1 - min(abs(x - mid) / mid, 1) * 0.75
                        var tick = Path()
                        tick.move(to: CGPoint(x: x, y: size.height * (major ? 0.18 : 0.38)))
                        tick.addLine(to: CGPoint(x: x, y: size.height * 0.82))
                        ctx.stroke(tick, with: .color(colors.text.opacity((major ? 0.75 : 0.4) * fade)), lineWidth: major ? 1.6 : 1)
                    }
                    var needle = Path()
                    needle.move(to: CGPoint(x: mid, y: 0)); needle.addLine(to: CGPoint(x: mid, y: size.height))
                    ctx.stroke(needle, with: .color(accent), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    ctx.fill(Path(ellipseIn: CGRect(x: mid - 4, y: -2, width: 8, height: 8)), with: .color(accent))
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2)
                    .onChanged { g in
                        if dragStart == nil { dragStart = value; haptic.prepare(); lastStep = Int((value / step).rounded()) }
                        let next = clamp((dragStart ?? value) - Double(g.translation.width / spacing) * step)
                        value = next
                        let s = Int((next / step).rounded())
                        if s != lastStep { lastStep = s; haptic.selectionChanged() }
                    }
                    .onEnded { _ in value = snap(value); dragStart = nil })
            }
            .frame(height: 34)
            .mask(LinearGradient(colors: [.clear, .black, .black, .clear], startPoint: .leading, endPoint: .trailing))
            RoundIconButton(systemImage: "plus", label: "Increase \(title.lowercased())") { value = snap(value + step) }
                .disabled(value >= range.upperBound).opacity(value >= range.upperBound ? 0.35 : 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(format(value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = snap(value + step)
            case .decrement: value = snap(value - step)
            @unknown default: break
            }
        }
    }
}

// MARK: - Segmented control

struct InstrumentSegments<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T
    let accent: Color
    @Namespace private var ns
    @Environment(\.colorScheme) private var scheme
    @Environment(\.brandReduceMotion) private var reduced
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        HStack(spacing: 4) {
            ForEach(options, id: \.0) { option in
                let on = option.0 == selection
                Button {
                    withAnimation(reduced ? nil : .spring(response: 0.3, dampingFraction: 0.8)) { selection = option.0 }
                } label: {
                    Text(option.1).font(.footnote.weight(.semibold))
                        .foregroundColor(on ? (colors.dark ? colors.background : .white) : colors.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            if on { Capsule().fill(accent).matchedGeometryEffect(id: "seg", in: ns) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(3)
        .background(Capsule().fill(colors.dark ? colors.elevated : colors.hairline.opacity(0.5)))
    }
}

// MARK: - Round icon button

struct RoundIconButton: View {
    let systemImage: String
    let label: String
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        Button(action: action) {
            Image(systemName: systemImage).font(.body.weight(.semibold)).foregroundColor(colors.text)
                .frame(width: 44, height: 44)
                .background(Circle().fill(colors.dark ? colors.elevated : colors.surface))
                .overlay(Circle().strokeBorder(colors.hairline, lineWidth: 1))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label)
    }
}

// MARK: - Shutter

/// Capture shutter: 72-point ring with a filled centre. Always the same size and place under the live preview.
struct ShutterButton: View {
    let accent: Color
    let enabled: Bool
    var label = "Capture original"
    /// B24: shows a red stop square while a video is recording.
    var recording = false
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(enabled ? accent : colors.hairline, lineWidth: 4)
                if recording { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(red: 0.9, green: 0.28, blue: 0.3)).padding(20) }
                else { Circle().fill(enabled ? accent : colors.secondaryText.opacity(0.35)).padding(9) }
            }
            .frame(width: CaptureLayout.shutter, height: CaptureLayout.shutter)
            .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityHint(!enabled ? "Available when the camera is ready" : label == "Capture original" ? "Saves a standard photo to Laboratory" : label)
    }
}

/// Simulator-only stand-in for the live preview in CI layout screenshots. Plainly labelled; not an image of anything.
struct CameraLayoutPlaceholder: View {
    var body: some View {
        ZStack {
            Color(brandHex: 0x10131C)
            Canvas { ctx, size in
                var grid = Path()
                for i in 1..<3 {
                    let x = size.width * Double(i) / 3, y = size.height * Double(i) / 3
                    grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height))
                    grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y))
                }
                ctx.stroke(grid, with: .color(.white.opacity(0.14)), lineWidth: 1)
            }
            VStack(spacing: 6) {
                Image(systemName: "video.slash").font(.title2)
                Text("Camera layout preview").font(.subheadline.weight(.semibold))
                Text("No camera is running").font(.caption)
            }
            .foregroundColor(.white.opacity(0.85))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Observation viewport

/// The observation viewer. It fills most of the instrument screen, carries an instrument reticle,
/// a source badge and the display-zoom readout, and supports pinch, drag (telescope) and double-tap reset.
struct ObservationViewport<Content: View>: View {
    let instrument: Instrument
    let sourceBadge: String
    let synthetic: Bool
    let live: Bool
    @Binding var zoom: Double
    @Binding var pan: CGSize
    let allowPan: Bool
    let accessibilityText: String
    @ViewBuilder var content: Content
    @State private var pinchBase: Double?
    @State private var dragBase: CGSize?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.brandReduceMotion) private var reduced

    private func limit(_ z: Double) -> Double { (z - 1) / 2 }
    private func clampPan(_ p: CGSize, _ z: Double) -> CGSize {
        let b = limit(z)
        return CGSize(width: min(b, max(-b, p.width)), height: min(b, max(-b, p.height)))
    }

    var body: some View {
        let colors = BrandColors.resolve(scheme)
        let accent = instrument == .microscope ? colors.micro : colors.cosmic
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        GeometryReader { geo in
            ZStack {
                Color.black
                content
                    .frame(width: geo.size.width, height: geo.size.height)
                    .scaleEffect(live ? 1 : zoom)
                    .offset(x: live ? 0 : geo.size.width * pan.width, y: live ? 0 : geo.size.height * pan.height)
                ReticleOverlay(instrument: instrument, accent: accent)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                VStack {
                    HStack(alignment: .top) {
                        StatusChip(text: sourceBadge, tone: live ? (instrument == .microscope ? .micro : .cosmic) : (synthetic ? .caution : .micro))
                            .environment(\.colorScheme, .dark)
                            .background(Capsule().fill(.black.opacity(0.85)))
                        Spacer()
                        if !live {
                            Text(InstrumentFormat.zoom(zoom))
                                .font(.system(.footnote, design: .monospaced).weight(.semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(Capsule().fill(.black.opacity(0.85)))
                        }
                    }
                    Spacer()
                    HStack {
                        Text(live ? "Live preview · not saved until you capture" : "Display only · not optical magnification")
                            .font(.caption2.weight(.medium)).foregroundColor(.white)
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(Capsule().fill(.black.opacity(0.85)))
                        Spacer()
                    }
                }
                .padding(12)
                // Overlay labels must not cover the observation at the largest text sizes.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(LinearGradient(colors: [accent.opacity(0.65), colors.hairline.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
            .shadow(color: accent.opacity(colors.dark ? 0.18 : 0.10), radius: 24, y: 8)
            .contentShape(shape)
            .gesture(live ? nil : MagnificationGesture()
                .onChanged { s in
                    if pinchBase == nil { pinchBase = zoom }
                    let z = min(4, max(1, (pinchBase ?? 1) * Double(s)))
                    zoom = z
                    if allowPan { pan = clampPan(pan, z) }
                }
                .onEnded { _ in pinchBase = nil })
            .simultaneousGesture(live || !allowPan ? nil : DragGesture(minimumDistance: 4)
                .onChanged { g in
                    guard zoom > 1 else { return }
                    if dragBase == nil { dragBase = pan }
                    let base = dragBase ?? .zero
                    pan = clampPan(CGSize(width: base.width + g.translation.width / geo.size.width,
                                          height: base.height + g.translation.height / geo.size.height), zoom)
                }
                .onEnded { _ in dragBase = nil })
            .onTapGesture(count: 2) {
                guard !live else { return }
                withAnimation(reduced ? nil : .spring(response: 0.4, dampingFraction: 0.85)) { zoom = 1; pan = .zero }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityValue(live ? "Live preview" : "Display zoom \(InstrumentFormat.zoom(zoom))")
        .accessibilityHint(live ? "" : "Pinch to zoom the display. Double-tap to reset.")
        .accessibilityAdjustableAction { direction in
            guard !live else { return }
            switch direction {
            case .increment: zoom = min(4, zoom + 0.25)
            case .decrement: zoom = max(1, zoom - 0.25); pan = clampPan(pan, zoom)
            @unknown default: break
            }
        }
    }
}

/// Instrument chrome drawn over the viewer: a circular field stop for the microscope,
/// framing brackets and a centre reticle for the telescope. Purely decorative.
struct ReticleOverlay: View {
    let instrument: Instrument
    let accent: Color
    var body: some View {
        Canvas { ctx, size in
            let cx = Double(size.width) / 2, cy = Double(size.height) / 2
            if instrument == .microscope {
                let r = Double(min(size.width, size.height)) * 0.47
                var stop = Path(CGRect(origin: .zero, size: size))
                stop.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
                ctx.fill(stop, with: .color(.black.opacity(0.55)), style: FillStyle(eoFill: true))
                ctx.stroke(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r)), with: .color(accent.opacity(0.7)), lineWidth: 1.2)
                for i in 0..<72 {
                    let a = Double(i) * .pi / 36
                    let inner: Double = r - (i % 6 == 0 ? 9 : 4)
                    var t = Path()
                    t.move(to: CGPoint(x: cx + inner * cos(a), y: cy + inner * sin(a)))
                    t.addLine(to: CGPoint(x: cx + r * cos(a), y: cy + r * sin(a)))
                    ctx.stroke(t, with: .color(.white.opacity(i % 6 == 0 ? 0.55 : 0.25)), lineWidth: 1)
                }
                for (dx, dy) in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] {
                    var l = Path()
                    l.move(to: CGPoint(x: cx + dx * 8, y: cy + dy * 8))
                    l.addLine(to: CGPoint(x: cx + dx * 22, y: cy + dy * 22))
                    ctx.stroke(l, with: .color(accent.opacity(0.85)), lineWidth: 1.2)
                }
            } else {
                let inset = 18.0, arm = 22.0, w = Double(size.width), h = Double(size.height)
                let corners: [(Double, Double, Double, Double)] = [(inset, inset, 1, 1), (w - inset, inset, -1, 1), (inset, h - inset, 1, -1), (w - inset, h - inset, -1, -1)]
                for (px, py, sx, sy) in corners {
                    var b = Path()
                    b.move(to: CGPoint(x: px + sx * arm, y: py)); b.addLine(to: CGPoint(x: px, y: py)); b.addLine(to: CGPoint(x: px, y: py + sy * arm))
                    ctx.stroke(b, with: .color(.white.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                }
                ctx.stroke(Path(ellipseIn: CGRect(x: cx - 14, y: cy - 14, width: 28, height: 28)), with: .color(accent.opacity(0.9)), lineWidth: 1.2)
                for (dx, dy) in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] {
                    var l = Path()
                    l.move(to: CGPoint(x: cx + dx * 20, y: cy + dy * 20))
                    l.addLine(to: CGPoint(x: cx + dx * 40, y: cy + dy * 40))
                    ctx.stroke(l, with: .color(.white.opacity(0.6)), lineWidth: 1)
                }
            }
        }
    }
}

// MARK: - Synthetic practice targets (clearly labelled, never presented as observations)

/// A resolution-chart style practice target for the microscope: bar groups and concentric rings.
struct MicroscopePracticeTarget: View {
    let contrast: Double
    var body: some View {
        Canvas { ctx, size in
            func tone(_ v: Double) -> Color { let t = min(1, max(0, (v - 0.5) * contrast + 0.5)); return Color(white: t) }
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(tone(0.9)))
            let cx = Double(size.width) / 2, cy = Double(size.height) / 2
            let s = Double(min(size.width, size.height))
            for i in 1...8 {
                let r = s * 0.032 * Double(i)
                ctx.stroke(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r)), with: .color(tone(0.2)), lineWidth: s * 0.01)
            }
            // Finer bar triplets in a band above (vertical) and below (horizontal), clear of the rings and inside the field stop.
            let widths: [Double] = (0..<4).map { s * 0.024 / pow(1.35, Double($0)) }
            let band = widths.reduce(0) { $0 + $1 * 7 } - widths[3] * 2
            var x = cx - band / 2
            for w in widths {
                for b in 0..<3 {
                    ctx.fill(Path(CGRect(x: x + Double(b) * 2 * w, y: cy - s * 0.31 - w * 3, width: w, height: w * 3)), with: .color(tone(0.08)))
                    ctx.fill(Path(CGRect(x: x, y: cy + s * 0.29 + Double(b) * 2 * w, width: w * 5, height: w)), with: .color(tone(0.08)))
                }
                x += w * 7
            }
        }
    }
}

/// A Siemens-star practice target for the telescope viewer.
struct TelescopePracticeTarget: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.88)))
            let c = CGPoint(x: Double(size.width) / 2, y: Double(size.height) / 2)
            let r = Double(min(size.width, size.height)) * 0.38
            let spokes = 36
            for i in 0..<spokes where i % 2 == 0 {
                let a0 = Double(i) / Double(spokes) * 2 * .pi, a1 = Double(i + 1) / Double(spokes) * 2 * .pi
                var p = Path()
                p.move(to: c)
                p.addArc(center: c, radius: r, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false)
                p.closeSubpath()
                ctx.fill(p, with: .color(Color(white: 0.12)))
            }
            ctx.stroke(Path(ellipseIn: CGRect(x: Double(c.x) - r, y: Double(c.y) - r, width: 2 * r, height: 2 * r)), with: .color(Color(white: 0.12)), lineWidth: 2)
        }
    }
}
#endif
