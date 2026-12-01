#if os(iOS)
import SwiftUI
struct AdvancedMicroscopyPanel:View{
    let sourceId:UUID?
    let sourceAvailable:Bool
    @State private var note=""
    @State private var operation=MicroscopyOperation.focusStack
    @State private var evidence=MicroscopyEvidence()
    private func binding(_ path:WritableKeyPath<MicroscopyEvidence,EvidenceState>)->Binding<Bool>{
        Binding(get:{evidence[keyPath:path] == .presentUnverified},set:{evidence[keyPath:path]=$0 ? .presentUnverified:.notAvailable})
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            Text("Research readiness only. Focus stacking, reconstruction, correction, calibrated measurements, cell counting and 3D analysis are not available.").foregroundColor(.secondary)
            Text(sourceId==nil ? "Practice note — synthetic pattern, not a specimen." : (sourceAvailable ? "Observation note — user-entered, unverified." : "Original unavailable — notes disabled."))
            TextEditor(text:$note).frame(minHeight:88,maxHeight:160).scrollContentBackground(.hidden).padding(6).background(RoundedRectangle(cornerRadius:10).fill(Color.primary.opacity(0.05))).accessibilityLabel("Temporary observation note").disabled(sourceId != nil && !sourceAvailable)
                .onChange(of:note){value in let bounded=MicroscopyNote.bounded(value);if bounded != value{note=bounded}}
            HStack{
                Text("Temporary; cleared on source change. Not a measurement or identification.").font(.caption).foregroundColor(.secondary)
                Spacer()
                Text("\(note.utf16.count)/500").font(.system(.caption,design:.monospaced)).foregroundColor(.secondary)
                Button("Clear"){note=""}.frame(minHeight:44)
            }
            SectionLabel(text:"Evidence checklist · self-reported")
            Group{
                Toggle("Original capture provenance",isOn:binding(\.original))
                Toggle("Capture geometry",isOn:binding(\.geometry))
                Toggle("Focus evidence",isOn:binding(\.focus))
                Toggle("Known-scale reference",isOn:binding(\.scaleReference))
                Toggle("Uncertainty evidence",isOn:binding(\.uncertainty))
                Toggle("Resolved structure evidence",isOn:binding(\.resolvedStructures))
                Toggle("Multiple views or focus-plane evidence",isOn:binding(\.multipleViews))
            }.disabled(sourceId==nil || !sourceAvailable)
            Picker("Research operation",selection:$operation){ForEach(MicroscopyOperation.allCases){op in Text(op.rawValue).tag(op)}}.pickerStyle(.menu)
            let missing=MicroscopyReadiness.missing(operation,evidence)
            Text(missing.isEmpty ? "All planning items marked present, but none verified." : "Missing planning evidence: "+missing.joined(separator:"; "))
            Text("Restricted — only validated calibration at matching geometry and focus and sufficiently resolved structures could support physical measurements or counts. Display zoom does not qualify.")
            Button{}label:{Label("Run analysis (restricted)",systemImage:"lock.fill").frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.bordered).disabled(!MicroscopyReadiness.available(operation))
        }.onChange(of:sourceId){_ in note="";evidence=MicroscopyEvidence()}.onChange(of:sourceAvailable){_ in note="";evidence=MicroscopyEvidence()}
    }
}
#endif
