#if os(iOS)
import SwiftUI
import AVFoundation
import UIKit
import ImageIO

enum HomeRoute: String, Hashable, CaseIterable { case microscope = "Microscope", telescope = "Telescope", laboratory = "Laboratory", settings = "Settings" }

public struct FoundationView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("microastra.reduceMotion") private var inAppReduceMotion = false
    @State private var launched = false
    @State private var path: [HomeRoute] = []
    private let store: ObservationStore
    private let skipLaunchForPreview: Bool
    public init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        store = ObservationStore(root: base.appendingPathComponent("MicroAstraObservations",isDirectory:true))
        var route: HomeRoute?
        var skip = false
        #if DEBUG
        // Debug-only hooks so CI can capture each screen for visual evidence; compiled out of release builds.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-microastra.previewRoute"), i + 1 < args.count { route = HomeRoute(rawValue: args[i + 1]) }
        skip = args.contains("-microastra.skipLaunch") || route != nil
        #endif
        _path = State(initialValue: route.map { [$0] } ?? [])
        skipLaunchForPreview = skip
    }
    private var reduced: Bool { MotionPolicy.reduced(system: systemReduceMotion, inApp: inAppReduceMotion) }
    public var body: some View {
        let colors = BrandColors.resolve(scheme)
        ZStack {
            NavigationStack(path: $path) {
                HomeView { path.append($0) }
                    .navigationDestination(for: HomeRoute.self) { route in
                        switch route {
                        case .microscope: InstrumentView(instrument: .microscope, store: store)
                        case .telescope: InstrumentView(instrument: .telescope, store: store)
                        case .laboratory: GalleryView(store: store)
                        case .settings: SettingsView(inAppReduceMotion: $inAppReduceMotion)
                        }
                    }
            }
            .tint(colors.micro)
            if !(launched || reduced || skipLaunchForPreview) {
                LaunchSequenceView { withAnimation(.easeOut(duration: 0.5)) { launched = true } }
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .environment(\.brandReduceMotion, reduced)
        // Once Home has been shown, never replay the launch (e.g. when reduce motion is switched off later).
        .onAppear { if reduced || skipLaunchForPreview { launched = true } }
    }
}

private struct HomeView: View {
    var open: (HomeRoute) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.brandReduceMotion) private var reduced
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        ZStack {
            colors.background.ignoresSafeArea()
            ApertureHalo().ignoresSafeArea()
            DepthField().ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    BrandLockup(markSize: 30, fontSize: 22).accessibilityAddTraits(.isHeader)
                    Text("COMPUTATIONAL OPTICAL IMAGING").font(.brandLabel).kerning(1.2).foregroundColor(colors.secondaryText)
                    TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduced)) { timeline in
                        let spin = sin(loopPhase(timeline.date, period: 24, reduced: reduced) * 2 * .pi) * 10
                        let glow = 0.55 + 0.35 * sin(loopPhase(timeline.date, period: 5, reduced: reduced, frozen: 0.5) * 2 * .pi)
                        Canvas { ctx, size in
                            drawApertureStar(&ctx, in: CGRect(origin: .zero, size: size), colors: colors, ApertureStarParams(glow: glow, spin: spin))
                        }
                        .frame(width: 220, height: 220)
                    }
                    .frame(maxWidth: .infinity).frame(height: 260)
                    .tilt3D()
                    .accessibilityElement().accessibilityLabel("MicroAstra logo. Drag to tilt.")
                    Text("From the microscopic\nto the cosmic.").font(.system(size: 34, weight: .light)).kerning(-0.5).foregroundColor(colors.text)
                    Text("Two instruments, one private, offline laboratory on your phone.").foregroundColor(colors.secondaryText)
                    HStack(spacing: 12) {
                        InstrumentCard(route: .microscope, subtitle: "Close-up viewer", open: open)
                        InstrumentCard(route: .telescope, subtitle: "Night-sky viewer", open: open)
                    }
                    HStack(spacing: 12) {
                        SecondaryTile(route: .laboratory, subtitle: "Your local observations", open: open)
                        SecondaryTile(route: .settings, subtitle: "Privacy, motion, engine", open: open)
                    }
                    Text("Offline · On-device storage · No account").font(.footnote).foregroundColor(colors.secondaryText).frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 24).padding(.vertical, 16)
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
                VStack(alignment: .leading, spacing: 10) {
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduced)) { timeline in
                        let phase = loopPhase(timeline.date, period: micro ? 14 : 20, reduced: reduced)
                        Canvas { ctx, size in
                            if micro { drawMicroscopeGlyph(&ctx, size: size, color: colors.text, accent: accent, phase: phase) }
                            else { drawTelescopeGlyph(&ctx, size: size, color: colors.text, accent: accent, phase: phase) }
                        }
                    }
                    .frame(width: 64, height: 64)
                    .accessibilityHidden(true)
                    Spacer(minLength: 0)
                    Text(route.rawValue).font(.title3.weight(.semibold)).foregroundColor(colors.text)
                    Text(subtitle).font(.subheadline).foregroundColor(colors.secondaryText)
                }
                .padding(18)
                .frame(maxWidth: .infinity, minHeight: 188, alignment: .leading)
            }
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("\(route.rawValue). \(subtitle)")
        .accessibilityHint("Opens the \(route.rawValue) section")
    }
}

private struct SecondaryTile: View {
    let route: HomeRoute
    let subtitle: String
    var open: (HomeRoute) -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let colors = BrandColors.resolve(scheme)
        Button { open(route) } label: {
            GlassPanel(corner: 18) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(route.rawValue).font(.headline).foregroundColor(colors.text)
                    Text(subtitle).font(.footnote).foregroundColor(colors.secondaryText)
                }
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
        }
        .buttonStyle(PressScaleStyle())
    }
}

private struct SafetyCallout: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        let fg = Color(brandHex: dark ? 0xFCD34D : 0x8A4C00)
        Text(text)
            .foregroundColor(Color(brandHex: dark ? 0xFDF3C7 : 0x3D2200))
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(fg.opacity(dark ? 0.2 : 0.1)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(fg.opacity(0.5), lineWidth: 1))
    }
}

private struct SettingsView: View {
    @Binding var inAppReduceMotion: Bool
    var body: some View {
        List {
            Section {
                Toggle(isOn: $inAppReduceMotion) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Reduce motion in MicroAstra")
                        Text("Removes the launch animation, depth field and transitions. The system Reduce Motion setting is always respected.").font(.footnote).foregroundColor(.secondary)
                    }
                }
            }
            Text("Privacy: observations stay in the app. No account, upload or analytics.")
            Text(captureValidationEnabled ? "Capture validation enabled" : "Camera access restricted")
            Text("Engine interface v\(EngineBridge.abiVersion)")
            Text("RAW, GPU, AI and scientific processing not enabled.")
            Text("Scientific AI: unavailable. No model or runtime approved. Recognition, structure detection, quality feedback, camera optimisation and AI confidence are not validated. No AI-generated observations. Collect independent evidence before attempting identification.")
            AdvancedControlsView()
            Text("Use system appearance, text size and VoiceOver settings.")
            Text("Visual effects are decorative brand graphics. They are not observations, reference images or scientific results.").font(.footnote).foregroundColor(.secondary)
        }
        .navigationTitle("Settings")
        .brandScreenBackground()
        .scaleShiftEntrance()
    }
}

private struct InstrumentView: View {
    let instrument:Instrument
    let store:ObservationStore
    @Environment(\.scenePhase) private var scene
    @StateObject private var camera=StandardCamera()
    @State private var acknowledged=false
    @State private var message=""
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                SafetyCallout(text: "Safety: never point your eyes or camera at the Sun. Solar observation is excluded. Software warnings do not provide eye or sensor protection.")
                Text("Camera permission is needed only to preview and capture a standard photo. Originals are stored locally until you delete them.")
                Text("Display zoom and optical resolution are not assessed. No scientific measurements.")
                if instrument == .microscope { MicroscopeWorkspace(store:store) }
                else { TelescopeWorkspace(store:store) }
                Toggle("I will use this camera only for safe, non-solar observation.",isOn:$acknowledged)
                    .onChange(of:acknowledged){if !$0{camera.stop()}}
                if !captureValidationEnabled { Text("Live camera access is restricted pending device and governance validation.") }
                Button("Start camera"){camera.requestAndStart(allowed:captureValidationEnabled && acknowledged && scene == .active)}.disabled(!captureValidationEnabled || !acknowledged || scene != .active || camera.active || camera.starting).frame(minHeight:44)
                if camera.active { CameraPreview(session:camera.session).frame(minHeight:220,idealHeight:280,maxHeight:320).accessibilityLabel("Live standard camera preview")
                    Button("Stop camera"){camera.stop()}.frame(minHeight:44)
                }
                Text(camera.status)
                Button("Capture original"){
                    camera.capture{ data in
                        do { _=try store.save(instrument:instrument,bytes:data);message="Original saved to Laboratory." }
                        catch { message="Storage failed; original was not saved." }
                    }
                }.buttonStyle(.borderedProminent).disabled(!camera.ready || !acknowledged).frame(minHeight:44)
                if !message.isEmpty{Text(message)}
            }.padding(24).scaleShiftEntrance()
        }.brandScreenBackground().navigationTitle(instrument.rawValue).onDisappear{camera.stop()}
         .onChange(of:scene){if $0 == .background{acknowledged=false;camera.stop()}}
    }
}
private struct GalleryView: View {
    let store:ObservationStore
    @State private var items:[Observation]=[]
    @State private var selected:Observation?
    @State private var thumbnail:UIImage?
    @State private var deleting=false
    @State private var failureMessage=""
    @State private var filter=LaboratoryFilter.all
    @State private var note=""
    @State private var showDraft=false
    private func clearSelection(){selected=nil;thumbnail=nil;note="";showDraft=false}
    private func refresh(){
        clearSelection()
        do{items=try store.list();failureMessage=""}catch{items=[];failureMessage="Local storage unavailable."}
    }
    private func choose(_ item:Observation){
        clearSelection();selected=item
        if let src=CGImageSourceCreateWithURL(item.url as CFURL,nil),
           let cg=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1024] as CFDictionary),cg.width<=1024,cg.height<=1024{
            thumbnail=UIImage(cgImage:cg)
        }
    }
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                Text("Personal Scientific Laboratory").font(.title2)
                Text("Local observation history • capture provenance unverified")
                Picker("Filter by instrument",selection:$filter){ForEach(LaboratoryFilter.allCases){f in Text(f.rawValue).tag(f)}}
                    .onChange(of:filter){_ in clearSelection()}
                Button("Refresh history"){refresh()}.frame(minHeight:44)
                if !failureMessage.isEmpty{Text(failureMessage)}
                let visible=LaboratoryRecord.history(items,filter:filter)
                if visible.isEmpty{Text("No observations in this filter.")}
                ForEach(visible){item in
                    Button("\(item.instrument.rawValue) · \(Date(timeIntervalSince1970:Double(item.createdMillis)/1000).formatted())"){choose(item)}.frame(minHeight:44)
                }
                if let item=selected{
                    Text("Local stored original • capture provenance unverified")
                    if let image=thumbnail{
                        Image(uiImage:image).resizable().scaledToFit().frame(maxHeight:300).accessibilityLabel("Saved original observation display preview")
                    }else{Text("Image could not be displayed.")}
                    ScientificIntegrityPanel(store:store,source:item).id(item.id)
                    if thumbnail != nil{
                        Text("Temporary notebook — user-entered notes, not verified observations")
                        TextEditor(text:Binding(get:{note},set:{note=LaboratoryRecord.boundedNote($0)})).frame(minHeight:100).accessibilityLabel("Observation note")
                        Text("\(note.utf16.count)/500 UTF-16 units. Not saved; cleared on selection, refresh or leaving Laboratory.")
                        Button(showDraft ? "Hide draft":"Preview report draft"){showDraft.toggle()}.frame(minHeight:44)
                        if showDraft{Text(LaboratoryRecord.report(item,note:note))}
                    }
                    Button("Delete original and metadata",role:.destructive){deleting=true}.frame(minHeight:44)
                }
                Text("Persistent notebook, spatial annotation, original-versus-processed comparison, measurement records, scientific reports, export and licensed reference downloads are restricted. No upload or telemetry introduced.")
            }.padding(24).scaleShiftEntrance()
        }.brandScreenBackground().navigationTitle("Laboratory").onAppear{refresh()}.onDisappear{clearSelection()}.confirmationDialog("Delete observation?",isPresented:$deleting,titleVisibility:.visible){
            Button("Delete original and metadata",role:.destructive){
                if let item=selected{do{try store.delete(id:item.id);refresh()}catch{failureMessage="Deletion failed."}}
            }
            Button("Cancel",role:.cancel){}
        }message:{Text("The original and associated metadata will be deleted from local storage.")}
    }
}
private struct CameraPreview:UIViewRepresentable {
    let session:AVCaptureSession
    func makeUIView(context:Context)->Preview { let view=Preview();view.layerView.session=session;view.layerView.videoGravity = .resizeAspect;return view }
    func updateUIView(_ uiView:Preview,context:Context){}
    final class Preview:UIView {
        override class var layerClass:AnyClass{AVCaptureVideoPreviewLayer.self}
        var layerView:AVCaptureVideoPreviewLayer{layer as! AVCaptureVideoPreviewLayer}
    }
}
#endif
