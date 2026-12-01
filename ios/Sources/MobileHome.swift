#if os(iOS)
import SwiftUI
import AVFoundation
import UIKit
import ImageIO

public struct FoundationView: View {
    @Environment(\.colorScheme) private var scheme
    private let store: ObservationStore
    public init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        store = ObservationStore(root: base.appendingPathComponent("MicroAstraObservations",isDirectory:true))
    }
    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    Text("Computational Optical Imaging Platform").font(.title2)
                    Text("From the microscopic to the cosmic.")
                    ForEach(Instrument.allCases,id:\.self) { instrument in
                        NavigationLink(instrument.rawValue) { InstrumentView(instrument:instrument,store:store) }.buttonStyle(.borderedProminent).frame(minHeight:44)
                    }
                    NavigationLink("Laboratory") { GalleryView(store:store) }.frame(minHeight:44)
                    NavigationLink("Settings") {
                        List {
                            Text("Privacy: observations stay in the app. No account, upload or analytics.")
                            Text(captureValidationEnabled ? "Capture validation enabled" : "Camera access restricted")
                            Text("Engine interface v\(EngineBridge.abiVersion)")
                            Text("RAW, GPU, AI and scientific processing not enabled.")
                            Text("Scientific AI: unavailable. No model or runtime approved. Recognition, structure detection, quality feedback, camera optimisation and AI confidence are not validated. No AI-generated observations. Collect independent evidence before attempting identification.")
                            AdvancedControlsView()
                            Text("Use system appearance, text size and VoiceOver settings.")
                        }.navigationTitle("Settings")
                    }.frame(minHeight:44)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(24)
            }.navigationTitle("MicroAstra")
        }.tint(scheme == .dark ? Color(red:130/255,green:168/255,blue:1) : Color(red:10/255,green:92/255,blue:1))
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
                Text("Safety: never point your eyes or camera at the Sun. Solar observation is excluded. Software warnings do not provide eye or sensor protection.").font(.body)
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
            }.padding(24)
        }.navigationTitle(instrument.rawValue).onDisappear{camera.stop()}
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
            }.padding(24)
        }.navigationTitle("Laboratory").onAppear{refresh()}.onDisappear{clearSelection()}.confirmationDialog("Delete observation?",isPresented:$deleting,titleVisibility:.visible){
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
