#if os(iOS)
import SwiftUI
import UIKit
import AVFoundation

/// Observation-first workspace for the Microscope and Telescope. The viewer dominates; display controls sit
/// directly under it; live camera, integrity and research planning are progressively disclosed below.
/// Restricted camera and scientific features stay restricted: only their presentation changed.
struct InstrumentStudio: View {
    let instrument: Instrument
    let store: ObservationStore
    @Environment(\.scenePhase) private var scene
    @Environment(\.colorScheme) private var scheme
    @StateObject private var camera = StandardCamera()

    // Source
    @State private var items: [Observation] = []
    @State private var thumbs: [UUID: UIImage] = [:]
    @State private var selected: Observation?
    @State private var image: UIImage?
    @State private var failure = ""
    // Display (bounded by MicroscopeDisplay / TelescopeDisplay)
    // Display state lives in the unit-tested MicroscopeDisplay / TelescopeDisplay models (bounds: zoom 1-4x,
    // contrast 75-125%, pan within (zoom-1)/2); the views only read and request changes through them.
    @State private var microDisplay = MicroscopeDisplay.initial
    @State private var teleDisplay = TelescopeDisplay.initial
    @State private var control = Control.zoom
    // Live camera
    @State private var acknowledged = false
    @State private var message = ""
    // Telescope planning acknowledgement
    @State private var planning = false

    enum Control: Hashable { case zoom, contrast, pan }

    /// Simulator-only debug hook for CI screenshots of the camera layout. It never starts a capture session: the
    /// viewer shows a labelled placeholder and the shutter stays disabled because no camera is ready.
    private let layoutPreview: Bool = {
        #if DEBUG && targetEnvironment(simulator)
        return ProcessInfo.processInfo.arguments.contains("-microastra.cameraLayoutPreview")
        #else
        return false
        #endif
    }()
    private var cameraMode: Bool { layoutPreview || CaptureLayout.mode(active: camera.active, starting: camera.starting) == .camera }

    private var micro: Bool { instrument == .microscope }

    private func resetDisplay() { microDisplay = .initial; teleDisplay = .initial }
    private var zoom: Double { micro ? microDisplay.zoom : teleDisplay.zoom }
    private var contrast: Double { microDisplay.contrast }
    private var pan: CGSize { micro ? .zero : CGSize(width: teleDisplay.x, height: teleDisplay.y) }
    private var zoomBinding: Binding<Double> {
        Binding(get: { zoom }, set: { z in
            if micro { microDisplay = microDisplay.zoomBy(z - microDisplay.zoom) ?? microDisplay }
            else { teleDisplay = teleDisplay.zoomBy(z - teleDisplay.zoom) ?? teleDisplay }
        })
    }
    private var contrastBinding: Binding<Double> {
        Binding(get: { contrast }, set: { c in microDisplay = microDisplay.contrastBy(c - microDisplay.contrast) ?? microDisplay })
    }
    private var panBinding: Binding<CGSize> {
        Binding(get: { pan }, set: { p in if !micro { panBy(p.width - teleDisplay.x, p.height - teleDisplay.y) } })
    }
    private func panBy(_ dx: Double, _ dy: Double) { teleDisplay = teleDisplay.pan(dx, dy) ?? teleDisplay }
    private func refresh() {
        selected = nil; image = nil; resetDisplay()
        let instrument = instrument
        // Listing and JPEG decoding happen off the main actor (ObservationLoading).
        Task { @MainActor in
            let result = await ObservationLoading.load(store, limit: 24, maxPixel: 160) { $0.instrument == instrument }
            items = result.items; thumbs = result.thumbs
            failure = result.failed ? "Local observations unavailable." : ""
        }
    }
    private func choose(_ item: Observation?) {
        selected = item; resetDisplay(); image = nil
        guard let item else { return }
        Task { @MainActor in
            let decoded = await ObservationLoading.image(item.url, maxPixel: 1024)
            if selected?.id == item.id { image = decoded }  // ignore a stale decode after another selection
        }
    }

    var body: some View {
        let colors = BrandColors.resolve(scheme)
        let accent = micro ? colors.micro : colors.cosmic
        GeometryReader { screen in
            if cameraMode {
                // Camera layout: no scrolling. Banner, live preview (all remaining height) and the capture bar are
                // on screen together for as long as the camera is starting or running (CaptureLayout contract).
                VStack(spacing: CaptureLayout.spacing) {
                    SafetyBanner().dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    viewer(accent: accent)
                        .frame(minHeight: CaptureLayout.minimumPreview, maxHeight: .infinity)
                        .layoutPriority(-1)
                    captureBar(colors: colors, accent: accent)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .frame(width: screen.size.width, height: screen.size.height, alignment: .top)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // Solar safety stays above the fold, before anything can be used.
                        SafetyBanner()
                        viewer(accent: accent)
                            .frame(height: max(280, min(screen.size.height * 0.48, screen.size.width * 1.2)))
                        sourceStrip(colors: colors, accent: accent)
                        controlDeck(colors: colors, accent: accent)
                        liveCamera(colors: colors, accent: accent)
                        details(colors: colors)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                    .scaleShiftEntrance()
                }
            }
        }
        .brandScreenBackground()
        .navigationTitle(instrument.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                StatusChip(text: captureValidationEnabled ? "Camera ready" : "Restricted", tone: captureValidationEnabled ? (micro ? .micro : .cosmic) : .restricted,
                           systemImage: captureValidationEnabled ? nil : "lock.fill")
            }
        }
        .onAppear { refresh() }
        .onDisappear { camera.stop() }
        .onChange(of: scene) { if $0 == .background { acknowledged = false; camera.stop() } }
    }

    // MARK: Viewer

    @ViewBuilder private func viewer(accent: Color) -> some View {
        let live = camera.active || layoutPreview
        let badge = layoutPreview ? "Layout preview · no camera" : live ? "Live camera" : (selected == nil ? "Synthetic practice target" : "Local original · display only")
        let a11y = layoutPreview ? "Camera layout preview. No camera is running." : live ? "Live standard camera preview" :
            (selected == nil ? (micro ? "Synthetic resolution practice target, not a microscopic specimen" : "Synthetic star-pattern practice target, not a real distant observation")
                             : (micro ? "Local microscope original, display preview" : "Saved telescope original preview"))
        ObservationViewport(instrument: instrument, sourceBadge: badge, synthetic: selected == nil, live: live,
                            zoom: zoomBinding, pan: panBinding, allowPan: !micro, accessibilityText: a11y) {
            if layoutPreview {
                CameraLayoutPlaceholder()
            } else if live {
                CameraPreview(session: camera.session)
            } else if selected == nil {
                if micro { MicroscopePracticeTarget(contrast: contrast) } else { TelescopePracticeTarget() }
            } else if let image {
                Image(uiImage: image).resizable().scaledToFit().contrast(micro ? contrast : 1)
            } else {
                Text("Original cannot be displayed.").font(.footnote).foregroundColor(.white.opacity(0.8))
            }
        }
    }

    // MARK: Source strip

    @ViewBuilder private func sourceStrip(colors: BrandColors, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionLabel(text: "Source")
                RoundIconButton(systemImage: "arrow.clockwise", label: "Refresh local originals") { refresh() }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    sourceTile(title: "Practice", subtitle: "Synthetic", selected: selected == nil, accent: accent, colors: colors) {
                        Image(systemName: micro ? "circle.grid.cross" : "scope").font(.title3).foregroundColor(colors.secondaryText)
                    } action: { choose(nil) }
                    .accessibilityLabel(micro ? "Use synthetic practice pattern" : "Use synthetic practice target")
                    ForEach(Array(items.enumerated()), id: \.element.id) { entry in
                        sourceTile(title: "Original \(entry.offset + 1)", subtitle: InstrumentFormat.date(entry.element.createdMillis),
                                   selected: selected?.id == entry.element.id, accent: accent, colors: colors) {
                            if let t = thumbs[entry.element.id] { Image(uiImage: t).resizable().scaledToFill() }
                            else { Image(systemName: "photo").foregroundColor(colors.secondaryText) }
                        } action: { choose(entry.element) }
                        .accessibilityLabel("Local \(instrument.rawValue.lowercased()) original \(entry.offset + 1)")
                    }
                }
                .padding(.vertical, 2)
            }
            if !failure.isEmpty { Text(failure).font(.footnote).foregroundColor(colors.secondaryText) }
            else if items.isEmpty { Text("No saved \(instrument.rawValue.lowercased()) originals yet. Captures appear here and in Laboratory.").font(.caption).foregroundColor(colors.secondaryText) }
        }
    }

    private func sourceTile<Thumb: View>(title: String, subtitle: String, selected on: Bool, accent: Color, colors: BrandColors,
                                         @ViewBuilder thumb: () -> Thumb, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                thumb()
                    .frame(width: 40, height: 40)
                    .background(colors.dark ? colors.background : colors.mistOrSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.footnote.weight(.semibold)).foregroundColor(colors.text)
                    Text(subtitle).font(.caption2).foregroundColor(colors.secondaryText).lineLimit(1)
                }
            }
            .padding(.leading, 6).padding(.trailing, 12).padding(.vertical, 6)
            .frame(minHeight: 52)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(colors.dark ? colors.elevated : colors.surface))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? accent : colors.hairline, lineWidth: on ? 1.5 : 1))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Control deck

    @ViewBuilder private func controlDeck(colors: BrandColors, accent: Color) -> some View {
        GlassPanel(corner: 20) {
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    InstrumentSegments(options: micro ? [(Control.zoom, "Zoom"), (.contrast, "Contrast")] : [(Control.zoom, "Zoom"), (.pan, "Pan")],
                                       selection: $control, accent: accent)
                    RoundIconButton(systemImage: "arrow.counterclockwise", label: "Reset display") {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { resetDisplay() }
                    }
                }
                switch control {
                case .zoom:
                    InstrumentDial(title: "Display zoom", value: zoomBinding,
                                   range: 1...4, step: 0.25, accent: accent, format: InstrumentFormat.zoom)
                case .contrast:
                    InstrumentDial(title: "Display contrast", value: contrastBinding, range: 0.75...1.25, step: 0.125 / 2, accent: accent, format: InstrumentFormat.percent)
                case .pan:
                    panPad(colors: colors, accent: accent)
                }
                Text(micro ? "Display zoom and contrast do not improve optical resolution. Originals are never modified."
                           : "Digital display zoom cannot add optical detail. Pan moves the display, not the camera.")
                    .font(.caption).foregroundColor(colors.secondaryText).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
        }
        .disabled(camera.active)
        .opacity(camera.active ? 0.5 : 1)
    }

    @ViewBuilder private func panPad(colors: BrandColors, accent: Color) -> some View {
        let b = (zoom - 1) / 2
        HStack(spacing: 14) {
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow { Color.clear.frame(width: 44, height: 44); padButton("chevron.up", "Pan up", enabled: pan.height < b) { panBy(0, 0.125) }; Color.clear.frame(width: 44, height: 44) }
                GridRow {
                    padButton("chevron.left", "Pan left", enabled: pan.width < b) { panBy(0.125, 0) }
                    Circle().fill(accent.opacity(0.2)).frame(width: 12, height: 12).frame(width: 44, height: 44)
                    padButton("chevron.right", "Pan right", enabled: pan.width > -b) { panBy(-0.125, 0) }
                }
                GridRow { Color.clear.frame(width: 44, height: 44); padButton("chevron.down", "Pan down", enabled: pan.height > -b) { panBy(0, -0.125) }; Color.clear.frame(width: 44, height: 44) }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(zoom > 1 ? "Drag the viewer or use the pad." : "Zoom in to pan the display.").font(.footnote).foregroundColor(colors.text)
                Text(String(format: "Offset %+.2f, %+.2f", -pan.width + 0, pan.height + 0)).font(.system(.caption, design: .monospaced)).foregroundColor(colors.secondaryText)
            }
            Spacer(minLength: 0)
        }
    }

    private func padButton(_ icon: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        RoundIconButton(systemImage: icon, label: label, action: action).disabled(!enabled).opacity(enabled ? 1 : 0.35)
    }

    // MARK: Live camera

    @ViewBuilder private func liveCamera(colors: BrandColors, accent: Color) -> some View {
        GlassPanel(corner: 20) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "camera.aperture").font(.title3).foregroundColor(accent)
                        .frame(width: 36, height: 36).background(Circle().fill(accent.opacity(0.12)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Live camera").font(.subheadline.weight(.semibold)).foregroundColor(colors.text)
                        Text(captureValidationEnabled ? camera.status : "Restricted pending device and governance validation.")
                            .font(.caption).foregroundColor(colors.secondaryText).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    StatusChip(text: camera.active ? "On" : (captureValidationEnabled ? "Off" : "Locked"), tone: camera.active ? (micro ? .micro : .cosmic) : .restricted)
                }
                Toggle(isOn: $acknowledged) {
                    Text("I will use this camera only for safe, non-solar observation.").font(.footnote).foregroundColor(colors.text)
                }
                .tint(accent)
                .onChange(of: acknowledged) { if !$0 { camera.stop() } }
                HStack(spacing: 10) {
                    if camera.active {
                        Button { camera.stop() } label: { Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity, minHeight: 44) }
                            .buttonStyle(.bordered)
                    } else {
                        Button { camera.requestAndStart(allowed: captureValidationEnabled && acknowledged && scene == .active) } label: {
                            Label("Start camera", systemImage: "video.fill").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .disabled(!captureValidationEnabled || !acknowledged || scene != .active || camera.starting)
                    }
                    Button { captureOriginal() } label: { Label("Capture original", systemImage: "circle.inset.filled").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!camera.ready || !acknowledged)
                }
                .tint(accent)
                if !message.isEmpty { Text(message).font(.footnote).foregroundColor(colors.text) }
                Text("Camera permission is used only to preview and capture a standard photo. Originals stay on this device until you delete them.")
                    .font(.caption).foregroundColor(colors.secondaryText)
            }
            .padding(14)
        }
    }

    // MARK: Capture bar (camera layout)

    private func captureOriginal() {
        let store = store, instrument = instrument
        camera.capture { data in
            // The fsync-backed save runs off the main actor; only the message and refresh return to it.
            Task { @MainActor in
                let saved = await Task.detached(priority: .userInitiated) { (try? store.save(instrument: instrument, bytes: data)) != nil }.value
                message = saved ? "Original saved to Laboratory." : "Storage failed; original was not saved."
                if saved { refresh() }
            }
        }
    }

    /// Stop, shutter and latest result in one fixed bar under the live preview. Capped at the largest standard text
    /// size so the bar keeps its height and never pushes the shutter off screen.
    @ViewBuilder private func captureBar(colors: BrandColors, accent: Color) -> some View {
        HStack(spacing: 12) {
            Button { camera.stop(); message = "" } label: {
                Label("Stop", systemImage: "stop.fill").font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered).tint(accent)
            .disabled(!camera.active && !camera.starting)
            ShutterButton(accent: accent, enabled: camera.ready && acknowledged, action: captureOriginal)
            Text(layoutPreview ? "Layout preview" : (message.isEmpty ? (camera.ready ? "Ready" : camera.status) : message))
                .font(.caption).foregroundColor(colors.secondaryText).lineLimit(2).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("Camera status: " + (message.isEmpty ? camera.status : message))
        }
        .frame(height: CaptureLayout.bar)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    // MARK: Details (progressive disclosure)

    @ViewBuilder private func details(colors: BrandColors) -> some View {
        VStack(spacing: 10) {
            DetailCard(title: "Scientific integrity", systemImage: "checkmark.seal", summary: selected == nil ? "Practice target · not an observation" : "Local original · provenance unverified") {
                ScientificIntegrityPanel(store: store, source: selected).id(selected?.id)
            }
            if micro {
                DetailCard(title: "Microscopy research planning", systemImage: "list.bullet.clipboard", summary: "Notes and evidence checklist · analysis restricted") {
                    AdvancedMicroscopyPanel(sourceId: selected?.id, sourceAvailable: image != nil)
                }
                DetailCard(title: "Observation guide", systemImage: "lightbulb", summary: "Preparing a safe close-up observation") {
                    Text("Choose a stationary fibre on a clean flat surface, or observe a small insect without trapping, harming or disturbing it. Use diffuse ambient light. Do not use lasers, the Sun or intense lights.")
                    Text("Live coarse and fine focus, illumination, capture and video recording are restricted pending native hardware and safety validation. No optical performance is asserted.").foregroundColor(colors.secondaryText)
                }
            } else {
                DetailCard(title: "Capture planning", systemImage: "camera.metering.matrix", summary: "Lens, focus and exposure inventory · offline only") {
                    Toggle(isOn: $planning) { Text("I am planning only safe, non-solar terrestrial observations.") }
                    if TelescopeSafety.eligibleForPlanning(.terrestrial, planning) {
                        Text("Reported capabilities are not validated; focus values are not measured distances.").foregroundColor(colors.secondaryText)
                        AdvancedControlsView()
                    }
                }
                DetailCard(title: "Astronomy research planner", systemImage: "moon.stars", summary: "Offline planning · no sky map or live capture") {
                    AstronomyPlanningPanel()
                }
                DetailCard(title: "Observation guide", systemImage: "lightbulb", summary: "Preparing a safe terrestrial observation") {
                    Text("Use a stationary distant object in diffuse daylight, keep away from the Sun, respect privacy and use a stable support if you already have one. No stabilisation performance is established.")
                    Text("Live lens switching, manual distant focus, exposure execution, stabilisation and capture are restricted.").foregroundColor(colors.secondaryText)
                    Button("Live telescope restricted") {}.disabled(!TelescopeSafety.liveAvailable).frame(minHeight: 44)
                }
            }
        }
    }
}

extension BrandColors {
    /// Tile well colour on light backgrounds.
    var mistOrSurface: Color { dark ? elevated : Color(brandHex: BrandPalette.mist) }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> Preview { let view = Preview(); view.layerView.session = session; view.layerView.videoGravity = .resizeAspect; return view }
    func updateUIView(_ uiView: Preview, context: Context) {}
    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var layerView: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}
#endif
