#if os(iOS)
import AVFoundation
import SwiftUI
import UIKit

/// Debug-only simulator hooks for CI screenshots. `stage` opens a flow stage directly (SunSafety, Camera, Result);
/// `cameraLayout` renders the camera screen with a labelled placeholder and never starts a capture session.
enum FlowPreview {
    static let stage: String? = {
        #if DEBUG && targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-microastra.previewRoute"), i + 1 < args.count, ["SunSafety", "Camera", "Result"].contains(args[i + 1]) {
            return args[i + 1]
        }
        return nil
        #else
        return nil
        #endif
    }()
    static let cameraLayout: Bool = {
        #if DEBUG && targetEnvironment(simulator)
        return ProcessInfo.processInfo.arguments.contains("-microastra.cameraLayoutPreview") || FlowPreview.stage == "Camera"
        #else
        return false
        #endif
    }()
}

/// Microscope and Telescope flow, following the design mock-ups: mode screen, Sun safety check (Telescope, every
/// camera session), live camera with preview and shutter on one screen, then the stacked result to save or discard.
/// Mirrors android/.../CaptureFlow.kt.
struct InstrumentFlow: View {
    enum Stage { case mode, camera, result, analyse, sky }
    let instrument: Instrument
    let store: ObservationStore
    var openLaboratory: () -> Void
    @Environment(\.scenePhase) private var scene
    @Environment(\.colorScheme) private var scheme
    @StateObject private var camera = BurstCamera()
    @State private var stage: Stage
    @State private var mode = CaptureMode.stack
    @State private var sunSheet: Bool
    @State private var sunConfirmed = false
    @State private var note = ""
    @State private var outcome: ResultProcessor.Outcome?
    @State private var processing: String
    @State private var saved: Observation?
    @State private var saveError = ""
    @State private var tool = AnalysisTool.measure
    @State private var pendingVideo: PendingVideo?
    @State private var videoNote = ""
    private let calibrations = CalibrationStore(file: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MicroAstraCalibrations", isDirectory: true).appendingPathComponent("calibrations.json"))

    init(instrument: Instrument, store: ObservationStore, openLaboratory: @escaping () -> Void) {
        self.instrument = instrument
        self.store = store
        self.openLaboratory = openLaboratory
        let hook = FlowPreview.stage
        _stage = State(initialValue: FlowPreview.cameraLayout ? .camera : hook == "Result" ? .result : .mode)
        _sunSheet = State(initialValue: hook == "SunSafety" && instrument == .telescope)
        _processing = State(initialValue: hook == "Result" ? "Aligning and stacking on device" : "")
    }

    private var micro: Bool { instrument == .microscope }
    private var synthetic: Bool { FlowPreview.stage == "Result" }

    private func startCamera() {
        guard CameraStartGate.canStart(instrument, sunConfirmed: sunConfirmed, buildEnabled: captureValidationEnabled, permissionGranted: true,
                                       foreground: scene == .active) else {
            note = captureValidationEnabled ? "" : "The camera is off in this build."
            return
        }
        note = ""
        stage = .camera
    }

    private func leaveCamera() {
        camera.stop()
        sunConfirmed = false  // the Sun check is per camera session
        stage = .mode
    }

    private func handle(_ frames: [Data], _ lens: String, _ geometry: CaptureGeometry?) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let captureMode = mode, instrument = instrument
        outcome = nil; saved = nil; saveError = ""
        processing = "Preparing frames"
        stage = .result
        DispatchQueue.global(qos: .userInitiated).async {
            let result = ResultProcessor.process(instrument: instrument, mode: captureMode, lens: lens, frames: frames, now: now, capture: geometry) { p in
                DispatchQueue.main.async { processing = p }
            }
            DispatchQueue.main.async {
                outcome = result
                processing = ""
            }
        }
    }

    /// B24: starts or stops a microscope recording. The recording goes into a pending set that is committed (with
    /// provenance) or removed when it ends.
    private func toggleVideo() {
        if camera.recordingSince != nil { camera.stopVideo(); return }
        guard pendingVideo == nil else { return }
        guard let pending = try? store.beginVideo(instrument: instrument, now: Int64(Date().timeIntervalSince1970 * 1000)) else {
            videoNote = "Local storage unavailable. Nothing was recorded."
            return
        }
        videoNote = ""
        if camera.startVideo(to: pending.file, freeBytes: store.freeBytes() ?? 0) { pendingVideo = pending } else {
            store.discardVideo(pending)
            videoNote = camera.status
        }
    }

    private func handleVideo(_ outcome: BurstCamera.VideoOutcome) {
        guard let pending = pendingVideo else { return }
        pendingVideo = nil
        let store = store, lens = camera.lens ?? "Rear lens"
        videoNote = "Saving video…"
        Task { @MainActor in videoNote = await VideoSaving.save(store: store, pending: pending, outcome: outcome, lens: lens) }
    }

    private func save() {
        guard let o = outcome else { return }
        let store = store
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try store.saveResult(instrument: o.instrument, originals: o.originals, resultPNG: o.resultPNG,
                                                       provenanceJSON: Provenance.json(o.provenance), now: o.provenance.createdMillis) }
            DispatchQueue.main.async {
                saved = try? result.get()
                saveError = saved == nil ? "Storage failed. Nothing was saved." : ""
            }
        }
    }

    var body: some View {
        let colors = BrandColors.resolve(scheme)
        let accent = micro ? colors.micro : colors.cosmic
        Group {
            switch stage {
            case .mode:
                ModeScreen(instrument: instrument, accent: accent, mode: $mode, note: note, openSky: { stage = .sky }) {
                    if CameraStartGate.needsSunCheck(instrument) { sunSheet = true } else { startCamera() }
                }
            case .camera:
                CameraScreen(instrument: instrument, accent: accent, camera: camera, mode: $mode, sunConfirmed: sunConfirmed, placeholder: FlowPreview.cameraLayout,
                             videoBusy: pendingVideo != nil, videoNote: videoNote,
                             openLaboratory: { camera.stop(); openLaboratory() }, toggleVideo: toggleVideo)
            case .result:
                ResultScreen(instrument: instrument, accent: accent, outcome: outcome, processing: processing, saved: saved, saveError: saveError,
                             synthetic: synthetic,
                             discard: { outcome = nil; saved = nil; stage = .camera },
                             save: save, openLaboratory: openLaboratory,
                             captureAgain: { outcome = nil; saved = nil; stage = .camera },
                             analyse: { tool = $0; stage = .analyse })
            case .sky:
                SkyScreen(accent: accent)
            case .analyse:
                if let o = outcome, let image = o.analysis {
                    if tool == .count {
                        CountScreen(accent: accent, image: image, geometry: o.geometry, calibrations: calibrations)
                    } else {
                        AnalysisScreen(tool: tool, accent: accent, image: image, geometry: o.geometry, calibrations: calibrations, intrinsics: o.intrinsics)
                    }
                } else {
                    Color.clear.onAppear { stage = .result }
                }
            }
        }
        .brandScreenBackground()
        .navigationTitle(stage == .sky ? "Sky now" : stage == .analyse ? tool.title : stage == .result ? (outcome?.mode == .single ? "Photo" : outcome?.mode == .focus ? "Focus stack" : outcome?.mode == .stars ? "Star stack" : outcome?.mode == .lucky ? "Lucky stack" : "Stacked result") : instrument.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(stage != .mode)
        .toolbar {
            if stage != .mode {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        if stage == .sky { stage = .mode } else if stage == .analyse { stage = .result } else if stage == .camera || synthetic { leaveCamera() } else { outcome = nil; saved = nil; stage = .camera }
                    } label: { Image(systemName: "chevron.left").font(.body.weight(.semibold)) }
                    .accessibilityLabel("Back")
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                if stage == .camera {
                    StatusChip(text: FlowPreview.cameraLayout ? "Preview" : "Live", tone: micro ? .micro : .cosmic)
                } else if stage == .mode {
                    StatusChip(text: "On-device", systemImage: "lock.shield")
                }
            }
        }
        .sheet(isPresented: $sunSheet) {
            SunSafetySheet(onCancel: { sunSheet = false }) {
                sunSheet = false
                sunConfirmed = true
                startCamera()
            }
        }
        .onAppear {
            camera.onBurst = { frames, lens, geometry in handle(frames, lens, geometry) }
            camera.onVideo = { outcome in handleVideo(outcome) }
            if synthetic && outcome == nil {
                let instrument = instrument
                DispatchQueue.global(qos: .userInitiated).async {
                    let preview = SyntheticPreview.outcome(instrument)
                    DispatchQueue.main.async { outcome = preview; processing = "" }
                }
            }
        }
        .onChange(of: scene) { phase in
            if phase != .active && stage == .camera { leaveCamera() }
        }
        .onDisappear { camera.stop() }
    }
}

// MARK: - Shared chrome

struct CompactSafetyLine: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        let fg = Color(brandHex: dark ? 0xFCD34D : 0x8A4C00)
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").font(.footnote.weight(.bold)).foregroundColor(fg)
            Text("Never point the camera at the Sun. Solar viewing is excluded.")
                .font(.caption.weight(.medium)).foregroundColor(Color(brandHex: dark ? 0xFDF3C7 : 0x3D2200)).lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(fg.opacity(dark ? 0.16 : 0.1)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(fg.opacity(0.45), lineWidth: 1))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .combine)
    }
}

private struct IconTile: View {
    let systemImage: String
    let accent: Color
    var size: CGFloat = 36
    var body: some View {
        Image(systemName: systemImage).font(.system(size: size * 0.45, weight: .semibold)).foregroundColor(accent)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size / 3, style: .continuous).fill(accent.opacity(0.14)))
            .accessibilityHidden(true)
    }
}

private struct InfoRow<Trailing: View>: View {
    let systemImage: String?
    let accent: Color
    let title: String
    let detail: String?
    var value: String?
    @ViewBuilder var trailing: Trailing
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        HStack(spacing: 12) {
            if let systemImage { IconTile(systemImage: systemImage, accent: accent, size: 34) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).foregroundColor(colors.text)
                if let detail { Text(detail).font(.caption).foregroundColor(colors.secondaryText).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            if let value { Text(value).font(.subheadline).foregroundColor(colors.secondaryText) }
            trailing
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }
}

extension InfoRow where Trailing == EmptyView {
    init(systemImage: String?, accent: Color, title: String, detail: String?, value: String? = nil) {
        self.init(systemImage: systemImage, accent: accent, title: title, detail: detail, value: value) { EmptyView() }
    }
}

struct Hairline: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View { Rectangle().fill(BrandColors.resolve(scheme).hairline).frame(height: 1) }
}

/// Overlay label drawn on the preview; always dark with white text so it reads over any image.
private struct PreviewLabel: View {
    let text: String
    var body: some View {
        Text(text).font(.caption2.weight(.semibold)).kerning(0.5).foregroundColor(.white).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.72)))
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

// MARK: - Mode screen (mock-ups 03 / 04)

private struct ModeScreen: View {
    let instrument: Instrument
    let accent: Color
    @Binding var mode: CaptureMode
    let note: String
    var openSky: () -> Void = {}
    var openCamera: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        let micro = instrument == .microscope
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    SafetyBanner()
                    GlassPanel(corner: 20, accent: true) {
                        HStack(spacing: 14) {
                            IconTile(systemImage: micro ? "circle.hexagongrid" : "sparkles", accent: accent, size: 52)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(instrument.rawValue).font(.title2.weight(.semibold)).foregroundColor(colors.text)
                                Text(micro ? "Close-up subjects with the phone camera alone. No clip-on lens." : "Distant subjects and the night sky, with the phone camera alone.")
                                    .font(.subheadline).foregroundColor(colors.secondaryText).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(16)
                    }
                    SectionLabel(text: "Session").padding(.horizontal, 4).padding(.top, 4)
                    GlassPanel(corner: 18) {
                        VStack(spacing: 0) {
                            InfoRow(systemImage: "camera.aperture", accent: accent, title: "Lens",
                                    detail: micro ? "Closest-focusing rear lens, chosen automatically" : "Longest rear lens, chosen automatically", value: "Auto")
                            Hairline()
                            Button {
                                let modes = CaptureMode.available(instrument)
                                mode = modes[((modes.firstIndex(of: mode) ?? 0) + 1) % modes.count]
                            } label: {
                                InfoRow(systemImage: "square.stack.3d.up", accent: accent, title: "Capture", detail: mode.detail, value: mode.label) {
                                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundColor(colors.secondaryText)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Switches between the capture modes")
                            Hairline()
                            if !micro {
                                Button(action: openSky) {
                                    InfoRow(systemImage: "sparkles", accent: accent, title: "Sky now",
                                            detail: "Sun, Moon, planets and bright stars from your location, worked out offline") {
                                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundColor(colors.secondaryText)
                                    }
                                }
                                .buttonStyle(.plain)
                                Hairline()
                            }
                            InfoRow(systemImage: "lock.shield", accent: accent, title: "Keep original frames", detail: "Always saved with the result for later checks") {
                                Toggle("", isOn: .constant(true)).labelsHidden().disabled(true).tint(accent).accessibilityValue("Always on")
                            }
                        }
                    }
                    SectionLabel(text: "Tips").padding(.horizontal, 4).padding(.top, 4)
                    GlassPanel(corner: 18) {
                        Text(micro ? "1  Rest the phone on something steady.\n2  Light the subject evenly, with no direct glare.\n3  Move closer until the preview looks sharp, then capture."
                                   : "1  Rest the phone on something steady.\n2  Let your eyes and the screen adjust to the dark.\n3  Keep the Sun out of view at all times.")
                            .font(.subheadline).lineSpacing(5).foregroundColor(colors.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    }
                    if !note.isEmpty { Text(note).font(.subheadline).foregroundColor(colors.text) }
                }
                .padding(.horizontal, 16).padding(.bottom, 12)
            }
            VStack(spacing: 8) {
                Button(action: openCamera) {
                    Label(captureValidationEnabled ? "Open camera" : "Camera off in this build", systemImage: "camera.fill")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(.borderedProminent).tint(accent)
                .disabled(!captureValidationEnabled)
                Text(!captureValidationEnabled ? "Release builds keep the camera off until the Sponsor authorises a release."
                     : micro ? "Nothing is saved until you press the shutter." : "A Sun safety check is shown before the camera starts.")
                    .font(.caption).foregroundColor(colors.secondaryText).multilineTextAlignment(.center)
            }
            .padding(16)
        }
    }
}

// MARK: - Sun safety check (mock-up 05)

struct SunSafetySheet: View {
    var onCancel: () -> Void
    var onContinue: () -> Void
    @State private var understood = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        let caution = Color(brandHex: colors.dark ? 0xFCD34D : 0x8A4C00)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: "sun.max.trianglebadge.exclamationmark").font(.system(size: 30, weight: .semibold)).foregroundColor(caution)
                    .frame(width: 64, height: 64)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(caution.opacity(0.16)))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(caution.opacity(0.5), lineWidth: 1))
                    .accessibilityHidden(true)
                Text("Never aim at the Sun").font(.title2.weight(.bold)).foregroundColor(colors.text).accessibilityAddTraits(.isHeader)
                Text("Looking at the Sun, directly or through a phone screen, can permanently damage your eyes. It can also damage the camera sensor.")
                    .font(.subheadline).foregroundColor(colors.secondaryText).fixedSize(horizontal: false, vertical: true)
                GlassPanel(corner: 16) {
                    Text("•  Solar observation is not supported by MicroAstra.\n•  Software warnings do not protect eyes or sensors.\n•  Keep the Sun out of frame, including at sunrise and sunset.")
                        .font(.subheadline).lineSpacing(5).foregroundColor(colors.text)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }
                Button { understood.toggle() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: understood ? "checkmark.square.fill" : "square").font(.title2).foregroundColor(understood ? colors.cosmic : colors.secondaryText)
                        Text("I understand and will keep the Sun out of view").font(.body.weight(.medium)).foregroundColor(colors.text)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(understood ? [.isSelected] : [])
                .accessibilityValue(understood ? "Checked" : "Not checked")
                Button(action: onContinue) { Text("Continue to camera").font(.headline).frame(maxWidth: .infinity, minHeight: 52) }
                    .buttonStyle(.borderedProminent).tint(colors.cosmic).disabled(!understood)
                Button(action: onCancel) { Text("Cancel").font(.headline).frame(maxWidth: .infinity, minHeight: 52) }
                    .buttonStyle(.bordered).tint(colors.text)
            }
            .padding(20)
        }
        .background((colors.dark ? colors.surface : colors.background).ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - Live camera (mock-up 06)

private struct CameraScreen: View {
    let instrument: Instrument
    let accent: Color
    @ObservedObject var camera: BurstCamera
    @Binding var mode: CaptureMode
    let sunConfirmed: Bool
    let placeholder: Bool
    var videoBusy = false
    var videoNote = ""
    var openLaboratory: () -> Void
    var toggleVideo: () -> Void = {}
    @State private var details = false
    @Environment(\.scenePhase) private var scene
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let colors = BrandColors.resolve(scheme)
        let recording = camera.recordingSince != nil
        let capturing = camera.capturing > 0 || recording || videoBusy
        // Camera layout: no scrolling. Safety line, live preview (all remaining height), mode and zoom, then the
        // shutter bar, all on screen together (CaptureLayout contract).
        VStack(spacing: CaptureLayout.spacing) {
            CompactSafetyLine()
            ZStack {
                Color.black
                if placeholder { CameraLayoutPlaceholder() } else { CameraPreview(session: camera.session) }
                VStack {
                    HStack {
                        if mode == .video {
                            TimelineView(.periodic(from: .now, by: 0.25)) { context in
                                PreviewLabel(text: camera.recordingSince.map { since in
                                    "● REC \(VideoSummary.clock(Int64(context.date.timeIntervalSince(since) * 1000))) / \(VideoSummary.clock(Int64(camera.recordingLimit) * 1000)) · NO AUDIO"
                                } ?? "VIDEO · UP TO \(VideoPolicy.maxSeconds) S · NO AUDIO")
                            }
                        } else {
                            PreviewLabel(text: mode == .single ? "SINGLE PHOTO" : mode == .focus ? "FOCUS SWEEP · \(mode.frames) FRAMES" : mode == .stars ? "STARS · \(mode.frames) FRAMES" : mode == .lucky ? "PLANET · \(mode.frames) FRAMES" : "STACK · \(mode.frames) FRAMES")
                        }
                        Spacer()
                        PreviewLabel(text: String(format: "%.1f×", locale: Locale(identifier: "en_US_POSIX"), camera.zoom))
                    }
                    Spacer()
                    if camera.capturing > 0 { PreviewLabel(text: "Frame \(min(camera.captured + 1, camera.capturing)) of \(camera.capturing)") }
                    Spacer()
                    HStack {
                        PreviewLabel(text: recording ? "Recording · tap the shutter to stop" : capturing ? "Capturing · hold steady" : (camera.ready || placeholder) ? "Live · not saved until you capture" : camera.status)
                            .accessibilityAddTraits(.updatesFrequently)
                        Spacer()
                    }
                }
                .padding(12)
                if details {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Camera details").font(.subheadline.weight(.semibold))
                        Text(camera.lens ?? "Lens not reported").font(.footnote)
                        Text("Zoom above 1× is a digital crop, not optical magnification.").font(.caption).opacity(0.8)
                    }
                    .foregroundColor(.white).padding(14)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.8)))
                    .padding(24)
                }
            }
            .frame(minHeight: CaptureLayout.minimumPreview, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(accent.opacity(0.5), lineWidth: 1))
            .layoutPriority(-1)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(placeholder ? "Camera layout preview. No camera is running." : "Live camera preview, not saved until you capture")
            HStack(spacing: 8) {
                InstrumentSegments(options: CaptureMode.available(instrument).map { ($0, $0.label) }, selection: $mode, accent: accent)
                    .disabled(capturing)
                if camera.zoomSteps.count > 1 {
                    InstrumentSegments(options: camera.zoomSteps.map { ($0, String(format: "%.0f×", locale: Locale(identifier: "en_US_POSIX"), $0)) },
                                       selection: Binding(get: { camera.zoom }, set: { camera.setZoom($0) }), accent: accent)
                        .disabled(capturing)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            HStack {
                RoundIconButton(systemImage: "square.grid.2x2", label: "Open Laboratory", action: openLaboratory)
                    .disabled(capturing).frame(maxWidth: .infinity)
                if mode == .video {
                    ShutterButton(accent: accent, enabled: !placeholder && scene == .active && (recording || (camera.ready && !capturing)),
                                  label: recording ? "Stop recording" : "Record video", recording: recording, action: toggleVideo)
                } else {
                    ShutterButton(accent: accent, enabled: !placeholder && camera.ready && !capturing && scene == .active) {
                        if mode == .focus { camera.captureFocusSweep(mode.frames) } else { camera.capture(mode.frames) }
                    }
                }
                RoundIconButton(systemImage: "info.circle", label: details ? "Hide camera details" : "Show camera details") { details.toggle() }
                    .frame(maxWidth: .infinity)
            }
            .frame(height: CaptureLayout.bar)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            if !videoNote.isEmpty {
                Text(videoNote).font(.footnote).foregroundColor(colors.secondaryText).frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .onAppear {
            guard !placeholder else { return }
            camera.start(instrument, allowed: CameraStartGate.canStart(instrument, sunConfirmed: sunConfirmed, buildEnabled: captureValidationEnabled,
                                                                       permissionGranted: true, foreground: scene == .active))
        }
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect
        return view
    }
    func updateUIView(_ uiView: Preview, context: Context) {}
    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        override func layoutSubviews() {
            super.layoutSubviews()
            if let c = previewLayer.connection, c.isVideoOrientationSupported { c.videoOrientation = BurstCamera.interfaceOrientation() }
        }
    }
}

// MARK: - Result (mock-up 07)

private struct ResultScreen: View {
    let instrument: Instrument
    let accent: Color
    let outcome: ResultProcessor.Outcome?
    let processing: String
    let saved: Observation?
    let saveError: String
    let synthetic: Bool
    var discard: () -> Void
    var save: () -> Void
    var openLaboratory: () -> Void
    var captureAgain: () -> Void
    var analyse: (AnalysisTool) -> Void = { _ in }
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let colors = BrandColors.resolve(scheme)
        let stack = outcome?.mode != .single
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ZStack {
                        Color.black
                        if let image = outcome?.display {
                            Image(decorative: image, scale: 1).resizable().interpolation(.medium).scaledToFit()
                        } else {
                            Image(systemName: "square.stack.3d.up").font(.title).foregroundColor(.white.opacity(0.6))
                        }
                        VStack {
                            HStack { PreviewLabel(text: "\(instrument.rawValue.uppercased()) · \(stack ? "STACK" : "SINGLE")"); Spacer() }
                            Spacer()
                            HStack {
                                if synthetic { PreviewLabel(text: "Synthetic test pattern · not a capture") }
                                else if outcome?.stacked == true { PreviewLabel(text: "Grey working copy · originals kept") }
                                Spacer()
                            }
                        }
                        .padding(12)
                    }
                    .frame(height: max(200, UIScreen.main.bounds.height * 0.38))
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(accent.opacity(0.5), lineWidth: 1))
                    .accessibilityElement()
                    .accessibilityLabel(outcome?.display == nil ? "Result not ready" : (outcome?.stacked == true ? "Stacked grey result" : "Captured photo"))
                    GlassPanel(corner: 18) {
                        VStack(alignment: .leading, spacing: 8) {
                            if !processing.isEmpty {
                                Text(processing).font(.subheadline.weight(.medium)).foregroundColor(colors.text)
                                ProgressView().progressViewStyle(.linear).tint(accent)
                            } else {
                                Text(outcome?.message ?? (saveError.isEmpty ? "No result." : saveError)).font(.subheadline).foregroundColor(colors.text)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Text(outcome?.mode == .focus ? "Shared C++ engine · translation registration · per-pixel sharpest frame" : outcome?.mode == .stars ? "Shared C++ engine · star matching (turn and shift) · aligned mean stack" : outcome?.mode == .lucky ? "Shared C++ engine · sharpest frames chosen · translation alignment · mean stack" : "Shared C++ engine · translation registration · aligned mean stack").font(.caption).foregroundColor(colors.secondaryText)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .accessibilityElement(children: .combine)
                    }
                    SectionLabel(text: "Details").padding(.horizontal, 4)
                    GlassPanel(corner: 18) {
                        VStack(spacing: 0) {
                            InfoRow(systemImage: nil, accent: accent, title: "Frames requested", detail: nil, value: String((outcome?.mode ?? .stack).frames))
                            Hairline()
                            InfoRow(systemImage: nil, accent: accent, title: "Frames aligned", detail: nil, value: outcome.map { o in String(o.stars.flatMap { $0.status == EngineBridge.ok ? $0.alignedCount : nil } ?? o.lucky.flatMap { $0.status == EngineBridge.ok ? $0.stackedCount : nil } ?? o.shifts?.count ?? 0) } ?? "—")
                            Hairline()
                            InfoRow(systemImage: nil, accent: accent, title: "Largest shift", detail: nil,
                                    value: outcome?.shifts.map { StackSummary.formatShift(StackSummary.largestShift($0)) } ?? "—")
                            Hairline()
                            InfoRow(systemImage: nil, accent: accent, title: "Originals kept", detail: nil,
                                    value: synthetic ? "None · synthetic" : saved != nil ? "Yes · saved on this device" : "Yes · with the result")
                        }
                    }
                    if outcome?.analysis != nil && processing.isEmpty {
                        SectionLabel(text: "Analyse").padding(.horizontal, 4)
                        GlassPanel(corner: 18) {
                            VStack(spacing: 0) {
                                ForEach(Array(AnalysisTool.available(instrument).enumerated()), id: \.offset) { i, t in
                                    if i > 0 { Hairline() }
                                    Button { analyse(t) } label: {
                                        InfoRow(systemImage: t.systemImage, accent: accent, title: t.title, detail: nil) {
                                            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundColor(colors.secondaryText)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    Text("Shifts are measured on the grey working copy (longest side \(Gray8.maxSide) px). Values are engineering outputs, not measurements.")
                        .font(.caption).foregroundColor(colors.secondaryText).padding(.horizontal, 4)
                    if !saveError.isEmpty && outcome != nil { Text(saveError).font(.subheadline).foregroundColor(.red) }
                }
                .padding(.horizontal, 16).padding(.bottom, 12)
            }
            HStack(spacing: 10) {
                if saved == nil {
                    Button(action: discard) { Label("Discard", systemImage: "trash").lineLimit(1).frame(maxWidth: .infinity, minHeight: 52) }
                        .buttonStyle(.bordered).tint(colors.text).disabled(!processing.isEmpty || synthetic)
                    Button(action: save) { Text("Save to Laboratory").font(.headline).frame(maxWidth: .infinity, minHeight: 52) }
                        .buttonStyle(.borderedProminent).tint(accent).disabled(outcome == nil || !processing.isEmpty || synthetic)
                } else {
                    Button(action: captureAgain) { Text("Capture again").frame(maxWidth: .infinity, minHeight: 52) }
                        .buttonStyle(.bordered).tint(colors.text)
                    Button(action: openLaboratory) { Text("Saved · open Laboratory").font(.headline).frame(maxWidth: .infinity, minHeight: 52) }
                        .buttonStyle(.borderedProminent).tint(accent)
                }
            }
            .padding(16)
        }
    }
}

/// Debug-only: runs the real engine on a labelled synthetic pattern so CI screenshots show the result layout.
enum SyntheticPreview {
    static func outcome(_ instrument: Instrument) -> ResultProcessor.Outcome {
        let w = 360, h = 270, stride = w + 48
        var state: UInt64 = 19
        let noise: [Int] = (0..<(stride * (h + 48))).map { _ in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % 200)
        }
        // Blurred noise computed once with a 20 px margin, then shifted copies are plain lookups.
        let m = 20, bw = w + 2 * m, bh = h + 2 * m
        var base = [UInt8](repeating: 0, count: bw * bh)
        for y in 0..<bh {
            for x in 0..<bw {
                var sum = 0
                for j in -4...4 { for i in -4...4 {
                    sum += noise[min(max(y + 4 + j, 0), h + 47) * stride + min(max(x + 4 + i, 0), stride - 1)]
                } }
                base[y * bw + x] = UInt8(min(max((sum / 81 - 100) * 8 + 128, 0), 255))
            }
        }
        let applied = [(0, 0), (6, -3), (-9, 5), (3, 11), (-2, -7), (12, 4), (-14, -10), (8, 15)]
        let frames: [[UInt8]] = applied.map { shift in
            (0..<(w * h)).map { k in base[(k / w - shift.1 + m) * bw + (k % w - shift.0 + m)] }
        }
        let burst = EngineBridge.burstStack(frames, width: w, height: h)
        let ok = burst.status == EngineBridge.ok
        let status = StackSummary.statusName(burst.status)
        let image = burst.pixels.flatMap { ResultProcessor.grayImage($0, width: burst.width, height: burst.height) }
        let input = ProvenanceInput(instrument: instrument, createdMillis: 0, platform: "ios", mode: .stack, lens: "Synthetic", framesRequested: CaptureMode.stack.frames,
                                    originals: [], engineAbi: Int(EngineBridge.abiVersion), engineStatus: status, workingWidth: w, workingHeight: h,
                                    shifts: ok ? burst.shifts : nil, failedFrame: nil, resultWidth: ok ? burst.width : nil, resultHeight: ok ? burst.height : nil)
        return ResultProcessor.Outcome(instrument: instrument, mode: .stack, originals: [], display: image, resultPNG: nil, shifts: ok ? burst.shifts : nil,
                                       provenance: input,
                                       message: ok ? "Synthetic test pattern: \(frames.count) shifted copies aligned and stacked by the engine (\(status)). Not a capture."
                                                   : "Synthetic test pattern: engine returned \(status). Not a capture.")
    }
}
#endif
