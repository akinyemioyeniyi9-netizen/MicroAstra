#if os(iOS)
import SwiftUI
import AVFoundation
import AVKit
import UIKit
import ImageIO
import Combine

enum HomeRoute: String, Hashable, CaseIterable { case microscope = "Microscope", telescope = "Telescope", laboratory = "Laboratory", settings = "Settings" }

public struct FoundationView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var launched = false
    @State private var path: [HomeRoute] = []
    private let store: ObservationStore
    private let skipLaunchForPreview: Bool
    private let launchFrameMs: Double?
    public init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        store = ObservationStore(root: base.appendingPathComponent("MicroAstraObservations",isDirectory:true))
        var route: HomeRoute?
        var skip = false
        var frame: Double?
        #if DEBUG
        // Debug-only hooks so CI can capture each screen for visual evidence; compiled out of release builds.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-microastra.previewRoute"), i + 1 < args.count {
            // Flow stages (simulator debug hooks in CaptureFlow.swift) open inside their instrument.
            switch args[i + 1] {
            case "SunSafety": route = .telescope
            case "Camera", "Result": route = .microscope
            default: route = HomeRoute(rawValue: args[i + 1])
            }
        }
        skip = args.contains("-microastra.skipLaunch") || route != nil
        if let i = args.firstIndex(of: "-microastra.launchFrameMs"), i + 1 < args.count { frame = Double(args[i + 1]) }
        #endif
        _path = State(initialValue: route.map { [$0] } ?? [])
        skipLaunchForPreview = skip
        launchFrameMs = frame
    }
    // Decorative motion also pauses in Low Power Mode to save battery; all ambient loops are capped at 30 fps.
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    private var reduced: Bool { MotionPolicy.reduced(system: systemReduceMotion) || lowPower }
    public var body: some View {
        let colors = BrandColors.resolve(scheme)
        ZStack {
            NavigationStack(path: $path) {
                HomeView { path.append($0) }
                    .navigationDestination(for: HomeRoute.self) { route in
                        switch route {
                        case .microscope: InstrumentFlow(instrument: .microscope, store: store) { path = [.laboratory] }
                        case .telescope: InstrumentFlow(instrument: .telescope, store: store) { path = [.laboratory] }
                        case .laboratory: GalleryView(store: store)
                        case .settings: SettingsView()
                        }
                    }
            }
            .tint(colors.micro)
            if let launchFrameMs {
                LaunchSequenceView(frozenMs: launchFrameMs) {}.zIndex(1)
            } else if !(launched || reduced || skipLaunchForPreview) {
                LaunchSequenceView { withAnimation(.easeOut(duration: 0.5)) { launched = true } }
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .environment(\.brandReduceMotion, reduced)
        // Once Home has been shown, never replay the launch (e.g. when reduce motion is switched off later).
        .onAppear {
            if reduced || skipLaunchForPreview { launched = true }
            #if DEBUG
            // Debug-only readiness marker so the screenshot job captures after the first real frame, not the launch screen.
            if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-microastra.") }) {
                DispatchQueue.main.async {
                    try? Data("ready".utf8).write(to: FileManager.default.temporaryDirectory.appendingPathComponent("microastra-preview-ready"))
                }
            }
            #endif
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }
}


// MARK: - Home

/// Home: one compact hero, the two instruments as the primary actions, and quiet secondary entries.
/// Fits a 6.1" iPhone without scrolling at default text size; scrolls only at larger accessibility sizes.
private struct HomeView: View {
    var open: (HomeRoute) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.brandReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = 30
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        ZStack {
            colors.background.ignoresSafeArea()
            ApertureHalo().ignoresSafeArea()
            DepthField().ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        BrandLockup(markSize: 26, fontSize: 20).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button { open(.settings) } label: {
                            Image(systemName: "gearshape").font(.body.weight(.semibold)).foregroundColor(colors.text)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(PressScaleStyle())
                        .accessibilityLabel("Settings")
                    }
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduced)) { timeline in
                        // A point of light runs cell -> lens -> star every 4 s; hidden when motion is reduced.
                        let travel = reduced ? -1 : loopPhase(timeline.date, period: 4, reduced: false) * 1.5 - 0.25
                        let glow = 0.55 + 0.35 * sin(loopPhase(timeline.date, period: 5, reduced: reduced, frozen: 0.5) * 2 * .pi)
                        Canvas { ctx, size in
                            drawFocalEye(&ctx, in: CGRect(origin: .zero, size: size), colors: colors, FocalEyeParams(glow: glow, photon: travel))
                        }
                        .frame(width: 260, height: 150)
                    }
                    .frame(maxWidth: .infinity).frame(height: 170)
                    .tilt3D()
                    .accessibilityElement().accessibilityLabel("MicroAstra logo")
                    VStack(alignment: .leading, spacing: 6) {
                        Text("From the microscopic\nto the cosmic.").font(.system(size: heroSize, weight: .light)).kerning(-0.5).foregroundColor(colors.text)
                        Text("ONE LENS · TWO WORLDS").font(.brandLabel).kerning(1.6).foregroundColor(colors.secondaryText)
                    }
                    // Side by side normally; stacked at accessibility text sizes so nothing truncates.
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        InstrumentCard(route: .microscope, subtitle: "Close-up, phone camera only", open: open)
                        InstrumentCard(route: .telescope, subtitle: "Distant subjects, night sky", open: open)
                    }
                    Button { open(.laboratory) } label: {
                        GlassPanel(corner: 18) {
                            HStack(spacing: 12) {
                                Image(systemName: "square.grid.2x2").font(.body.weight(.semibold)).foregroundColor(colors.cosmic)
                                    .frame(width: 36, height: 36).background(Circle().fill(colors.cosmic.opacity(0.12)))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Laboratory").font(.headline).foregroundColor(colors.text)
                                    Text("Your saved results, on this device").font(.footnote).foregroundColor(colors.secondaryText)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundColor(colors.secondaryText)
                            }
                            .padding(14)
                        }
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Opens the Laboratory")
                    let chips = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
                    chips {
                        StatusChip(text: "Offline", systemImage: "wifi.slash")
                        StatusChip(text: "On-device", systemImage: "iphone")
                        StatusChip(text: "No account", systemImage: "person.crop.circle.badge.xmark")
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 20).padding(.vertical, 8)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

private struct InstrumentCard: View {
    let route: HomeRoute
    let subtitle: String
    var open: (HomeRoute) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.brandReduceMotion) private var reduced
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        let micro = route == .microscope
        let accent = micro ? colors.micro : colors.cosmic
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            open(route)
        } label: {
            GlassPanel(corner: 24, accent: true) {
                VStack(alignment: .leading, spacing: 8) {
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduced)) { timeline in
                        let phase = loopPhase(timeline.date, period: micro ? 14 : 20, reduced: reduced)
                        Canvas { ctx, size in
                            if micro { drawMicroscopeGlyph(&ctx, size: size, color: colors.text, accent: accent, phase: phase) }
                            else { drawTelescopeGlyph(&ctx, size: size, color: colors.text, accent: accent, phase: phase) }
                        }
                    }
                    .frame(width: 56, height: 56)
                    .accessibilityHidden(true)
                    Spacer(minLength: 0)
                    Text(route.rawValue).font(.title3.weight(.semibold)).foregroundColor(colors.text)
                    HStack(spacing: 4) {
                        Text(subtitle).font(.subheadline).foregroundColor(colors.secondaryText)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right").font(.caption.weight(.bold)).foregroundColor(accent)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: 168, alignment: .leading)
            }
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("\(route.rawValue). \(subtitle)")
        .accessibilityHint("Opens the \(route.rawValue)")
    }
}

// MARK: - Settings

private struct SettingsView: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SettingsGroup(title: "Privacy") {
                    SettingsRow(icon: "lock.shield", title: "Stays on this device", detail: "No account, upload or analytics.")
                    SettingsRow(icon: "camera", title: "Camera", detail: captureValidationEnabled ? "On in this development build for testing. Release builds keep it off."
                                                                                       : "Off in this build. Release builds keep the camera off.") {
                        StatusChip(text: captureValidationEnabled ? "On" : "Off", tone: captureValidationEnabled ? .micro : .restricted,
                                   systemImage: captureValidationEnabled ? nil : "lock.fill")
                    }
                }
                SettingsGroup(title: "Processing") {
                    SettingsRow(icon: "cpu", title: "Engine interface", detail: "Shared C++ engine on this device.") {
                        Text("v\(EngineBridge.abiVersion)").font(.system(.footnote, design: .monospaced)).foregroundColor(colors.secondaryText)
                    }
                    SettingsRow(icon: "square.stack.3d.up", title: "Stacking", detail: "Up to \(EngineBridge.maxFrames) frames aligned (translation only) and averaged on a grey working copy.") {
                        StatusChip(text: "On", tone: .micro)
                    }
                    SettingsRow(icon: "wand.and.rays", title: "RAW, GPU and scientific processing", detail: "Not enabled.") {
                        StatusChip(text: "Off", tone: .restricted)
                    }
                    SettingsRow(icon: "brain", title: "Scientific AI", detail: "Unavailable. No model or runtime approved; recognition and AI confidence are not validated. No AI-generated observations.") {
                        StatusChip(text: "Off", tone: .restricted)
                    }
                }
                DetailCard(title: "Capture planning", systemImage: "camera.metering.matrix", summary: "Read-only lens, focus and exposure inventory") {
                    AdvancedControlsView()
                }
                DetailCard(title: "Microscopy research planning", systemImage: "list.bullet.clipboard", summary: "Notes and evidence checklist · analysis restricted") {
                    AdvancedMicroscopyPanel(sourceId: nil, sourceAvailable: false)
                }
                DetailCard(title: "Astronomy research planner", systemImage: "moon.stars", summary: "Offline planning · no sky map") {
                    AstronomyPlanningPanel()
                }
                SettingsGroup(title: "Accessibility") {
                    SettingsRow(icon: "textformat.size", title: "Appearance and text", detail: "Follows your system appearance, text size and VoiceOver.")
                    SettingsRow(icon: "figure.walk.motion", title: "Motion", detail: "Follows the system Reduce Motion setting.")
                }
                Text("Visual effects are decorative brand graphics. They are not observations, reference images or scientific results.")
                    .font(.caption).foregroundColor(colors.secondaryText).padding(.horizontal, 4)
            }
            .padding(16)
            .scaleShiftEntrance()
        }
        .brandScreenBackground()
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: title).padding(.horizontal, 4)
            GlassPanel(corner: 18) {
                VStack(alignment: .leading, spacing: 0) { content }
            }
        }
    }
}

private struct SettingsRow<Trailing: View>: View {
    let icon: String
    let title: String
    let detail: String
    @ViewBuilder var trailing: Trailing
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        // At accessibility text sizes the status moves under the text so words are not squeezed.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon).font(.body.weight(.semibold)).foregroundColor(colors.micro).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundColor(colors.text)
                    Text(detail).font(.caption).foregroundColor(colors.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            trailing
        }
        .padding(14)
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}

extension SettingsRow where Trailing == EmptyView {
    init(icon: String, title: String, detail: String) {
        self.init(icon: icon, title: title, detail: detail) { EmptyView() }
    }
}

// MARK: - Laboratory

/// Laboratory: a grid of the user's saved originals. Selecting one opens a focused detail sheet with the
/// viewer, integrity, a temporary note and the report draft. Nothing here processes or uploads images.
private struct GalleryView: View {
    let store: ObservationStore
    @Environment(\.colorScheme) private var scheme
    @State private var items: [Observation] = []
    @State private var thumbs: [UUID: UIImage] = [:]
    @State private var failureMessage = ""
    @State private var filter = LaboratoryFilter.all
    @State private var selected: Observation?
    @Environment(\.dynamicTypeSize) private var typeSize
    private func refresh() {
        // Listing and JPEG decoding happen off the main actor (ObservationLoading).
        Task { @MainActor in
            let result = await ObservationLoading.load(store, limit: 60, maxPixel: 240)
            items = result.items; thumbs = result.thumbs
            failureMessage = result.failed ? "Local storage unavailable." : ""
        }
    }
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        let visible = LaboratoryRecord.history(items, filter: filter)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Saved results").font(.title2.weight(.semibold)).foregroundColor(colors.text).accessibilityAddTraits(.isHeader)
                        Text("Stored on this device · originals kept with each result").font(.caption).foregroundColor(colors.secondaryText)
                    }
                    Spacer()
                    RoundIconButton(systemImage: "arrow.clockwise", label: "Refresh history") { refresh() }
                }
                InstrumentSegments(options: LaboratoryFilter.allCases.map { ($0, $0.rawValue) }, selection: $filter, accent: colors.micro)
                if !failureMessage.isEmpty { Text(failureMessage).font(.footnote).foregroundColor(colors.secondaryText) }
                if visible.isEmpty {
                    VStack(spacing: 12) {
                        FocalEyeMark(width: 120, height: 68).opacity(0.8).accessibilityHidden(true)
                        Text("No saved results yet").font(.headline).foregroundColor(colors.text)
                        Text("Results you save from the Microscope or Telescope appear here with their originals.").font(.footnote).foregroundColor(colors.secondaryText).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 40)
                } else {
                    let columns = typeSize.isAccessibilitySize ? 2 : 3
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                        ForEach(visible) { item in
                            Button { selected = item } label: { LabTile(item: item, thumb: thumbs[item.id]) }
                                .buttonStyle(PressScaleStyle())
                                .accessibilityLabel("\(item.instrument.rawValue) \(LabTile.kind(item)), \(InstrumentFormat.date(item.createdMillis))")
                        }
                    }
                }
                GlassPanel(corner: 18) {
                    HStack(spacing: 12) {
                        Image(systemName: "lock.shield").font(.body.weight(.semibold)).foregroundColor(colors.micro)
                            .frame(width: 34, height: 34).background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(colors.micro.opacity(0.14)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Private by default").font(.subheadline.weight(.semibold)).foregroundColor(colors.text)
                            Text("No upload, no account, no analytics").font(.caption).foregroundColor(colors.secondaryText)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .accessibilityElement(children: .combine)
                }
                DetailCard(title: "Restricted laboratory features", systemImage: "lock", summary: "Notebook, annotation, comparison, measurements, export") {
                    Text("Persistent notebook, spatial annotation, original-versus-processed comparison, measurement records, scientific reports, export and licensed reference downloads are restricted. No upload or telemetry introduced.")
                }
            }
            .padding(16)
            .scaleShiftEntrance()
        }
        .brandScreenBackground()
        .navigationTitle("Laboratory")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh() }
        .onChange(of: filter) { _ in selected = nil }
        .sheet(item: $selected) { item in
            LabDetail(store: store, item: item) { selected = nil; refresh() }
        }
    }
}

private struct LabTile: View {
    let item: Observation
    let thumb: UIImage?
    static func kind(_ item: Observation) -> String {
        item.video != nil ? "video" : item.result != nil ? "stacked result" : item.originals.count > 1 ? "\(item.originals.count) originals" : "original"
    }
    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black
            if let thumb { Image(uiImage: thumb).resizable().scaledToFill() }
            else { Image(systemName: item.instrument == .microscope ? "circle.hexagongrid" : "sparkles").font(.title2).foregroundColor(.white.opacity(0.6)) }
            HStack(spacing: 4) {
                Text(item.instrument == .microscope ? "Micro" : "Tele").font(.caption2.weight(.semibold)).foregroundColor(.white)
                Spacer(minLength: 0)
                if item.result != nil { Image(systemName: "square.stack.3d.up").font(.caption2.weight(.bold)).foregroundColor(.white) }
                if item.video != nil { Image(systemName: "play.fill").font(.caption2.weight(.bold)).foregroundColor(.white).accessibilityLabel("Video") }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Color.black.opacity(0.6))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
    }
}

/// B24: plays a saved recording in place (it has no audio track). Nothing is changed or exported.
private struct VideoPlayback: View {
    let url: URL
    @State private var player: AVPlayer?
    var body: some View {
        VideoPlayer(player: player)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .accessibilityLabel("Saved microscope video, no audio")
            .onAppear { if player == nil { player = AVPlayer(url: url) } }
            .onDisappear { player?.pause() }
    }
}

private struct LabDetail: View {
    let store: ObservationStore
    let item: Observation
    var dismiss: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var image: UIImage?
    @State private var loaded = false
    @State private var note = ""
    @State private var showDraft = false
    @State private var deleting = false
    @State private var failure = ""
    @State private var zoom = 1.0
    @State private var pan = CGSize.zero
    @State private var provenance: String?
    private var deleteTitle: String {
        item.video != nil ? "Delete video and record" : item.provenance != nil ? "Delete result, originals and record" : "Delete original and metadata"
    }
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let video = item.video {
                        VideoPlayback(url: video).frame(height: 340)
                    } else {
                        ObservationViewport(instrument: item.instrument, sourceBadge: item.result != nil ? "Stacked result · grey working copy" : "Local original · display only", synthetic: false, live: false,
                                            zoom: $zoom, pan: $pan, allowPan: item.instrument == .telescope,
                                            accessibilityText: "Saved \(item.instrument.rawValue.lowercased()) original, display preview") {
                            if let image { Image(uiImage: image).resizable().scaledToFit() }
                            else if loaded { Text("Image could not be displayed.").font(.footnote).foregroundColor(.white.opacity(0.8)) }
                        }
                        .frame(height: 340)
                    }
                    HStack(spacing: 6) {
                        StatusChip(text: item.instrument.rawValue, tone: item.instrument == .microscope ? .micro : .cosmic)
                        StatusChip(text: InstrumentFormat.date(item.createdMillis))
                    }
                    if item.provenance != nil {
                        GlassPanel(corner: 18) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.video != nil ? "Video as recorded · no audio" : item.result != nil ? "Stacked result · \(item.originals.count) originals kept" : "\(item.originals.count) original\(item.originals.count == 1 ? "" : "s") kept · not stacked")
                                    .font(.subheadline.weight(.semibold)).foregroundColor(colors.text)
                                Text("Provenance record saved with the files (provenance.json).").font(.caption).foregroundColor(colors.secondaryText)
                                if let provenance {
                                    Text(provenance).font(.system(.caption2, design: .monospaced)).foregroundColor(colors.secondaryText).lineLimit(12).textSelection(.enabled)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                        }
                    }
                    if item.video == nil {
                        DetailCard(title: "Scientific integrity", systemImage: "checkmark.seal", summary: "Local original · provenance unverified") {
                            ScientificIntegrityPanel(store: store, source: item)
                        }
                    }
                    if image != nil {
                        GlassPanel(corner: 18) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("Note").font(.subheadline.weight(.semibold)).foregroundColor(colors.text)
                                    Spacer()
                                    Text("\(note.utf16.count)/\(LaboratoryRecord.maxNoteUnits)").font(.system(.caption, design: .monospaced)).foregroundColor(colors.secondaryText)
                                }
                                TextEditor(text: Binding(get: { note }, set: { note = LaboratoryRecord.boundedNote($0) }))
                                    .frame(minHeight: 90).scrollContentBackground(.hidden)
                                    .padding(6).background(RoundedRectangle(cornerRadius: 10).fill(colors.background.opacity(0.6)))
                                    .accessibilityLabel("Observation note")
                                Text("Your words, not verified observations. Not saved; cleared when you close this original.").font(.caption).foregroundColor(colors.secondaryText)
                                Button(showDraft ? "Hide report draft" : "Preview report draft") { showDraft.toggle() }.frame(minHeight: 44)
                                if showDraft {
                                    Text(LaboratoryRecord.report(item, note: note)).font(.system(.caption, design: .monospaced)).foregroundColor(colors.text)
                                        .textSelection(.enabled)
                                }
                            }
                            .padding(14)
                        }
                    }
                    if !failure.isEmpty { Text(failure).font(.footnote).foregroundColor(colors.secondaryText) }
                    Button(role: .destructive) { deleting = true } label: {
                        Label(deleteTitle, systemImage: "trash")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(16)
            }
            .brandScreenBackground()
            .navigationTitle(item.video != nil ? "Video" : item.result != nil ? "Result" : "Original")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Delete observation?", isPresented: $deleting, titleVisibility: .visible) {
                Button(deleteTitle, role: .destructive) {
                    do { try store.delete(id: item.id); dismiss() } catch { failure = "Deletion failed." }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text(item.video != nil ? "The video and its provenance record will be deleted from this device." : item.provenance != nil ? "The result, every original frame and the provenance record will be deleted from this device."
                                                     : "The original and associated metadata will be deleted from local storage.") }
        }
        .task(id: item.id) {
            image = await ObservationLoading.image(item.url, maxPixel: 1024)
            loaded = true
            if let url = item.provenance { provenance = try? String(contentsOf: url, encoding: .utf8) }
        }
    }
}
#endif
