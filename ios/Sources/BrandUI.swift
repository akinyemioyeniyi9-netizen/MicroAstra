#if os(iOS)
import SwiftUI
import UIKit

// MARK: - Colours

extension Color {
    init(brandHex hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

struct BrandColors {
    let dark: Bool
    let background, surface, elevated, text, secondaryText, micro, cosmic, lens, star, hairline: Color

    static func resolve(_ scheme: ColorScheme) -> BrandColors { scheme == .dark ? .darkSet : .lightSet }

    static let darkSet = BrandColors(
        dark: true,
        background: Color(brandHex: BrandPalette.abyss), surface: Color(brandHex: BrandPalette.void), elevated: Color(brandHex: BrandPalette.nebula),
        text: Color(brandHex: BrandPalette.lumen), secondaryText: Color(brandHex: BrandPalette.haze),
        micro: Color(brandHex: BrandPalette.microDark), cosmic: Color(brandHex: BrandPalette.cosmicDark),
        lens: Color(brandHex: BrandPalette.lumen), star: Color(brandHex: BrandPalette.lumen), hairline: Color(brandHex: BrandPalette.hairlineDark))
    static let lightSet = BrandColors(
        dark: false,
        background: Color(brandHex: BrandPalette.mist), surface: Color(brandHex: BrandPalette.white), elevated: Color(brandHex: BrandPalette.white),
        text: Color(brandHex: BrandPalette.ink), secondaryText: Color(brandHex: BrandPalette.slate),
        micro: Color(brandHex: BrandPalette.microLight), cosmic: Color(brandHex: BrandPalette.cosmicLight),
        lens: Color(brandHex: BrandPalette.ink), star: Color(brandHex: BrandPalette.cosmicLight), hairline: Color(brandHex: BrandPalette.hairlineLight))
}

private struct BrandReduceMotionKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// True when decorative motion must be removed (system Reduce Motion).
    var brandReduceMotion: Bool {
        get { self[BrandReduceMotionKey.self] }
        set { self[BrandReduceMotionKey.self] = newValue }
    }
}

extension Font {
    static let brandLabel = Font.footnote.weight(.semibold) // 13 pt at default size; scales with Dynamic Type
}

// MARK: - Focal Eye mark

struct FocalEyeParams {
    var cell = 1.0, near = 1.0, lens = 1.0, far = 1.0, star = 1.0, glow = 0.0
    /// 0...1 draws a point of light travelling along the axis from cell to star; outside that range nothing is drawn.
    var photon = -1.0
}

/// Draws the Focal Eye (cell, five rays, one lens, focal star) into a Canvas context. Mirrors Android drawFocalEye.
/// The mark is 100 units wide and 56 tall, so it fits square and wide regions alike.
func drawFocalEye(_ ctx: inout GraphicsContext, in rect: CGRect, colors: BrandColors, _ p: FocalEyeParams = .init()) {
    typealias G = BrandGeometry
    let u = min(rect.width / 100, rect.height / 56)
    let origin = CGPoint(x: rect.midX - 50 * u, y: rect.midY - 50 * u)
    func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: origin.x + x * u, y: origin.y + y * u) }
    func mix(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
    func disc(_ c: CGPoint, _ r: Double) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }
    func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }
    let cellC = pt(G.cellX, G.axisY), starC = pt(G.starX, G.axisY), lensC = pt(G.lensX, G.axisY)

    if p.glow > 0 {
        ctx.fill(disc(cellC, 14 * u), with: .radialGradient(Gradient(colors: [colors.micro.opacity(0.35 * p.glow * p.cell), .clear]), center: cellC, startRadius: 0, endRadius: 14 * u))
        ctx.fill(disc(starC, 16 * u), with: .radialGradient(Gradient(colors: [colors.cosmic.opacity(0.45 * p.glow * p.star), .clear]), center: starC, startRadius: 0, endRadius: 16 * u))
    }
    // Lens glass: the overlap of two equal circles, opening vertically from the axis.
    let r = G.lensRadius, off = r - G.lensHalfThickness
    let half = asin(G.lensHalfHeight / r) * 180 / .pi
    var lensPath = Path()
    lensPath.addArc(center: pt(G.lensX - off, G.axisY), radius: r * u, startAngle: .degrees(-half), endAngle: .degrees(half), clockwise: false)
    lensPath.addArc(center: pt(G.lensX + off, G.axisY), radius: r * u, startAngle: .degrees(180 - half), endAngle: .degrees(180 + half), clockwise: false)
    lensPath.closeSubpath()
    let opening = clamp(p.lens)
    let squash = CGAffineTransform(translationX: 0, y: lensC.y).scaledBy(x: 1, y: max(opening, 0.0001)).translatedBy(x: 0, y: -lensC.y)
    if opening > 0 { ctx.fill(lensPath.applying(squash), with: .color(colors.cosmic.opacity(G.lensFill * opening))) }
    // Rays grow from the cell to the lens, then from the lens to the focus.
    let ray = StrokeStyle(lineWidth: G.rayWidth * u, lineCap: .round)
    for o in G.rayOffsets {
        let hit = pt(G.lensX, G.axisY + o)
        if p.near > 0 { var l = Path(); l.move(to: cellC); l.addLine(to: mix(cellC, hit, clamp(p.near))); ctx.stroke(l, with: .color(colors.micro), style: ray) }
        if p.far > 0 { var l = Path(); l.move(to: hit); l.addLine(to: mix(hit, starC, clamp(p.far))); ctx.stroke(l, with: .color(colors.cosmic), style: ray) }
    }
    if opening > 0 { ctx.stroke(lensPath.applying(squash), with: .color(colors.lens.opacity(opening)), style: StrokeStyle(lineWidth: G.lensWidth * u, lineJoin: .round)) }
    // Cell: membrane and nucleus, with a slight overshoot as it appears.
    if p.cell > 0 {
        let pop = p.cell * (p.cell < 1 ? 1 + 0.2 * sin(p.cell * .pi) : 1)
        ctx.stroke(disc(cellC, G.cellRadius * u * pop), with: .color(colors.micro), lineWidth: G.cellWidth * u)
        ctx.fill(disc(cellC, G.nucleusRadius * u * pop), with: .color(colors.micro))
    }
    // Photon: a point of light running along the axis.
    if p.photon >= 0 && p.photon <= 1 && p.far >= 1 {
        let at = mix(cellC, starC, p.photon)
        let tint = p.photon < (G.lensX - G.cellX) / (G.starX - G.cellX) ? colors.micro : colors.cosmic
        ctx.fill(disc(at, 3.2 * u), with: .radialGradient(Gradient(colors: [.white.opacity(0.9), tint.opacity(0.5), .clear]), center: at, startRadius: 0, endRadius: 3.2 * u))
    }
    // Focal star ignites with a slight overshoot.
    if p.star > 0 {
        let s = p.star * (p.star < 1 ? 1 + 0.25 * sin(p.star * .pi) : 1)
        let dirs: [(Double, Double)] = [(0, -1), (0.7071, -0.7071), (1, 0), (0.7071, 0.7071), (0, 1), (-0.7071, 0.7071), (-1, 0), (-0.7071, -0.7071)]
        var star = Path()
        for (i, d) in dirs.enumerated() {
            let rr = (i % 2 == 0 ? G.starArm : G.starInner) * s
            let q = pt(G.starX + d.0 * rr, G.axisY + d.1 * rr)
            if i == 0 { star.move(to: q) } else { star.addLine(to: q) }
        }
        star.closeSubpath()
        ctx.fill(star, with: .color(colors.star.opacity(clamp(p.star))))
    }
}

struct FocalEyeMark: View {
    var width: CGFloat
    var height: CGFloat
    var params = FocalEyeParams()
    @Environment(\.colorScheme) var scheme
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        Canvas { ctx, canvasSize in
            drawFocalEye(&ctx, in: CGRect(origin: .zero, size: canvasSize), colors: colors, params)
        }
        .frame(width: width, height: height)
        .accessibilityElement()
        .accessibilityLabel("MicroAstra logo")
    }
}

/// Mark + two-weight wordmark (Micro light, Astra bold), read as one element by VoiceOver.
struct BrandLockup: View {
    var markSize: CGFloat = 30
    var fontSize: CGFloat = 22
    /// Follows Dynamic Type (capped at 1.6x so the lockup stays on one line in navigation bars).
    @ScaledMetric(relativeTo: .title2) private var textScale: CGFloat = 1
    @Environment(\.colorScheme) var scheme
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        HStack(spacing: 8) {
            FocalEyeMark(width: markSize * 1.5, height: markSize)
            (Text("Micro").fontWeight(.light) + Text("Astra").fontWeight(.bold))
                .font(.system(size: fontSize * min(textScale, 1.6))).kerning(0.5).foregroundColor(colors.text)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("MicroAstra")
    }
}

// MARK: - Motion helpers

/// Seconds elapsed on a TimelineView date, wrapped to a 0..1 loop. Frozen when motion is reduced.
func loopPhase(_ date: Date, period: Double, reduced: Bool, frozen: Double = 0) -> Double {
    reduced ? frozen : date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
}

/// Decorative 3D depth field: perspective-projected points drifting toward the viewer.
/// Abstract brand texture only; it never represents captured or reference imagery. Hidden from VoiceOver.
struct DepthField: View {
    var count = 140
    var intensity = 1.0
    var forceDark = false
    @Environment(\.colorScheme) var scheme
    @Environment(\.brandReduceMotion) var reduced

    private struct Star { let x, y, z, size: Double; let micro: Bool }
    private static func makeStars(_ count: Int) -> [Star] {
        var seed: UInt64 = 20261201 // deterministic layout (LCG) so both runs look the same
        func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 11) / Double(1 << 53) }
        return (0..<count).map { _ in Star(x: next() * 2 - 1, y: next() * 2 - 1, z: next(), size: 0.6 + next() * 1.4, micro: next() > 0.5) }
    }
    private let stars: [Star]
    init(count: Int = 140, intensity: Double = 1, forceDark: Bool = false) {
        self.count = count; self.intensity = intensity; self.forceDark = forceDark
        stars = DepthField.makeStars(count)
    }

    var body: some View {
        let colors = forceDark ? BrandColors.darkSet : BrandColors.resolve(scheme)
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduced)) { timeline in
            let t = loopPhase(timeline.date, period: 60, reduced: reduced, frozen: 0.35)
            Canvas { ctx, size in
                let cx = size.width / 2, cy = size.height * 0.38
                let focal = min(size.width, size.height) * 0.9
                let base = colors.dark ? 1.0 : 0.55
                for s in stars {
                    var z = (s.z - t).truncatingRemainder(dividingBy: 1)
                    if z < 0 { z += 1 }
                    let depth = 0.08 + z * 1.6
                    let px = cx + s.x * focal / depth * 0.5
                    let py = cy + s.y * focal / depth * 0.5
                    guard px >= 0, px <= size.width, py >= 0, py <= size.height else { continue }
                    let near = min(max(1 - z, 0), 1)
                    let alpha = min(max(near * near * 0.85 * base * intensity, 0), 1)
                    let tint = s.micro ? colors.micro : colors.cosmic
                    let r = s.size * (0.6 + near * 2.2)
                    ctx.fill(Path(ellipseIn: CGRect(x: px - r, y: py - r, width: 2 * r, height: 2 * r)),
                             with: .color((near > 0.7 ? tint : colors.star).opacity(alpha)))
                }
            }
        }
        .drawingGroup() // rasterised offscreen by Metal
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Two slow, soft colour fields behind content.
struct ApertureHalo: View {
    @Environment(\.colorScheme) var scheme
    @Environment(\.brandReduceMotion) var reduced
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduced)) { timeline in
            let a = loopPhase(timeline.date, period: 18, reduced: reduced, frozen: 0.25) * 2 * .pi
            Canvas { ctx, size in
                let r = min(size.width, size.height) * 0.75
                let k = colors.dark ? 1.0 : 0.6
                let m = CGPoint(x: size.width * (0.2 + 0.08 * cos(a)), y: size.height * (0.18 + 0.05 * sin(a)))
                let c = CGPoint(x: size.width * (0.85 - 0.08 * cos(a)), y: size.height * (0.42 - 0.05 * sin(a)))
                for (p, col, o) in [(m, colors.micro, 0.16), (c, colors.cosmic, 0.18)] {
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)),
                             with: .radialGradient(Gradient(colors: [col.opacity(o * k), .clear]), center: p, startRadius: 0, endRadius: r))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 3D tilt: dragging rotates content around X/Y with perspective and springs back on release.
struct Tilt3D: ViewModifier {
    var maxDegrees: Double = 14
    @Environment(\.brandReduceMotion) var reduced
    @State var tilt = CGSize.zero
    func body(content: Content) -> some View {
        if reduced {
            content
        } else {
            content
                .rotation3DEffect(.degrees(-tilt.height), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
                .rotation3DEffect(.degrees(tilt.width), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
                .simultaneousGesture(DragGesture(minimumDistance: 4)
                    .onChanged { v in
                        tilt = CGSize(width: max(-maxDegrees, min(maxDegrees, v.translation.width / 8)),
                                      height: max(-maxDegrees, min(maxDegrees, v.translation.height / 8)))
                    }
                    .onEnded { _ in withAnimation(.spring(response: 0.5, dampingFraction: 0.45)) { tilt = .zero } })
        }
    }
}

extension View {
    func tilt3D(maxDegrees: Double = 14) -> some View { modifier(Tilt3D(maxDegrees: maxDegrees)) }

    /// Scale-shift entrance used on pushed screens: content settles from a slight zoom. Instant under reduced motion.
    func scaleShiftEntrance() -> some View { modifier(ScaleShiftEntrance()) }

    func brandScreenBackground() -> some View { modifier(BrandScreenBackground()) }
}

/// Brand background behind a pushed screen (lists hide their default background so it shows through).
struct BrandScreenBackground: ViewModifier {
    @Environment(\.colorScheme) var scheme
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(BrandColors.resolve(scheme).background.ignoresSafeArea())
    }
}

struct ScaleShiftEntrance: ViewModifier {
    @Environment(\.brandReduceMotion) var reduced
    @State var shown = false
    func body(content: Content) -> some View {
        content
            .scaleEffect(shown || reduced ? 1 : 0.94)
            .opacity(shown || reduced ? 1 : 0)
            .onAppear {
                guard !reduced else { shown = true; return }
                withAnimation(.easeOut(duration: BrandMotion.screenTransitionMs / 1000)) { shown = true }
            }
    }
}

/// Press feedback: subtle scale with spring return, plus a light haptic tick on release.
struct PressScaleStyle: ButtonStyle {
    @Environment(\.brandReduceMotion) var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduced ? BrandMotion.pressScale : 1)
            .animation(reduced ? nil : Animation.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Glass panel: translucent elevated surface with a hairline (optionally aperture-gradient) border.
struct GlassPanel<Content: View>: View {
    var corner: CGFloat = 20
    var accent = false
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) var scheme
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        content
            .background(shape.fill(colors.dark ? colors.elevated.opacity(0.78) : colors.surface.opacity(0.92)))
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.strokeBorder(
                accent ? AnyShapeStyle(LinearGradient(colors: [colors.micro.opacity(0.7), colors.cosmic.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing))
                       : AnyShapeStyle(colors.hairline), lineWidth: 1))
            .clipShape(shape)
    }
}

/// Moving light band for the optical sweep. position 0..1.
struct OpticalSweep: View {
    var position: Double
    var highlight: Color
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: highlight, location: 0.5), .init(color: .clear, location: 0.55)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: w)
                .offset(x: -w + position * w * 2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Instrument glyphs (decorative; not depictions of real observations)

func drawMicroscopeGlyph(_ ctx: inout GraphicsContext, size: CGSize, color: Color, accent: Color, phase: Double) {
    let c = CGPoint(x: size.width / 2, y: size.height / 2), r = Double(min(size.width, size.height)) / 2
    func circle(_ radius: Double, at p: CGPoint) -> Path { Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius)) }
    ctx.stroke(circle(r * 0.86, at: c), with: .color(color.opacity(0.9)), lineWidth: r * 0.08)
    ctx.stroke(circle(r * 0.58, at: c), with: .color(color.opacity(0.35)), lineWidth: r * 0.04)
    for i in 0..<5 {
        let a = (Double(i) * 72 + phase * 360) * .pi / 180
        let rr: Double = r * (0.22 + 0.07 * Double(i % 3))
        ctx.fill(circle(r * (0.07 + 0.02 * Double(i % 2)), at: CGPoint(x: c.x + rr * cos(a), y: c.y + rr * sin(a))), with: .color(accent.opacity(0.55 + 0.09 * Double(i))))
    }
}

func drawTelescopeGlyph(_ ctx: inout GraphicsContext, size: CGSize, color: Color, accent: Color, phase: Double) {
    let c = CGPoint(x: size.width / 2, y: size.height / 2), r = Double(min(size.width, size.height)) / 2
    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r * 0.86, y: c.y - r * 0.86, width: r * 1.72, height: r * 1.72)), with: .color(color.opacity(0.9)), lineWidth: r * 0.08)
    var orbit = Path()
    let start = 200 + phase * 360
    orbit.addArc(center: c, radius: r * 0.6, startAngle: .degrees(start), endAngle: .degrees(start + 120), clockwise: false)
    ctx.stroke(orbit, with: .color(accent.opacity(0.6)), style: StrokeStyle(lineWidth: r * 0.05, lineCap: .round))
    var star = Path()
    for i in 0..<8 {
        let a = (-90 + Double(i) * 45) * .pi / 180
        let rr: Double = i % 2 == 0 ? r * 0.36 : r * 0.07
        let p = CGPoint(x: c.x + rr * cos(a), y: c.y + rr * sin(a))
        if i == 0 { star.move(to: p) } else { star.addLine(to: p) }
    }
    star.closeSubpath()
    ctx.fill(star, with: .color(accent))
}

// MARK: - Launch sequence

/// Animated launch that follows the light: cell -> rays reach the lens -> lens forms -> rays focus -> star ignites -> wordmark.
/// The static system launch screen (LaunchBackground + LaunchMark) hands over on the same Abyss background.
/// Tap anywhere or "Skip" to continue. Never shown when motion is reduced.
struct LaunchSequenceView: View {
    /// Debug evidence only: render the sequence held at this time instead of playing it.
    var frozenMs: Double? = nil
    var onFinished: () -> Void
    @State var start = Date()
    @State var finished = false
    let colors = BrandColors.darkSet

    var body: some View {
        TimelineView(.animation) { timeline in
            let elapsed = frozenMs ?? timeline.date.timeIntervalSince(start) * 1000
            let f = LaunchTimeline.frame(elapsedMs: elapsed)
            ZStack {
                colors.background.ignoresSafeArea()
                DepthField(intensity: f.wordmark * 0.8, forceDark: true).ignoresSafeArea()
                VStack(spacing: 0) {
                    Canvas { ctx, size in
                        drawFocalEye(&ctx, in: CGRect(origin: .zero, size: size), colors: colors,
                                     FocalEyeParams(cell: f.cell, near: f.near, lens: f.lens, far: f.far, star: f.star, glow: max(f.cell * 0.6, f.star)))
                    }
                    .frame(width: 300, height: 168)
                    .scaleEffect(1.12 - 0.12 * f.lens)
                    Spacer().frame(height: 28)
                    // Fixed-size brand wordmark in the two-second launch animation (logotype); all app text scales.
                    (Text("Micro").fontWeight(.light) + Text("Astra").fontWeight(.bold))
                        .font(.system(size: 36)).kerning(1).foregroundColor(colors.text)
                        .scaleEffect(x: 1.04 - 0.04 * f.wordmark, y: 1)
                        .opacity(f.wordmark).offset(y: (1 - f.wordmark) * 24)
                    Spacer().frame(height: 10)
                    Text("ONE LENS · TWO WORLDS").font(.brandLabel).kerning(1.2).foregroundColor(colors.secondaryText)
                        .opacity(min(max(f.wordmark * 1.4 - 0.4, 0), 1))
                }
                VStack {
                    Spacer()
                    Button("Skip") { finish() }.foregroundColor(colors.secondaryText).frame(minWidth: 44, minHeight: 44).padding(.bottom, 16)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("MicroAstra. One lens, two worlds.")
        .onAppear { start = Date() }
        .task {
            guard frozenMs == nil else { return }
            try? await Task.sleep(nanoseconds: UInt64(BrandMotion.launchTotalMs * 1_000_000))
            finish()
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        onFinished()
    }
}
#endif
