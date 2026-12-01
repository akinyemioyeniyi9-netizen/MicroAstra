#if os(iOS)
import SwiftUI
struct ScientificIntegrityPanel:View{
    let store:ObservationStore
    let source:Observation?
    @State private var snapshot:IntegritySnapshot?
    @State private var status=""
    @State private var request=0
    var body:some View{
        VStack(alignment:.leading,spacing:8){
            StatusChip(text:ScientificIntegrity.origin(selected:source != nil).rawValue,tone:source == nil ? .caution : .neutral)
            Text("Captured, reconstructed, inferred and reference imagery are distinct categories. This viewer does not establish capture authenticity or produce reconstructed, inferred or reference observations.")
            if source != nil{
                Button{request+=1}label:{Label("Inspect current original bytes",systemImage:"number").frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.bordered)
                if !status.isEmpty{Text(status).foregroundColor(.secondary)}
                if let value=snapshot{
                    VStack(alignment:.leading,spacing:4){
                        Text("\(InstrumentFormat.bytes(value.length)) · stored \(InstrumentFormat.date(value.createdMillis))")
                        Text("SHA-256").font(.caption2.weight(.semibold)).foregroundColor(.secondary)
                        Text(value.sha256).font(.system(.caption2,design:.monospaced)).textSelection(.enabled).accessibilityLabel("SHA-256 fingerprint")
                        Text("Stored time is not a verified sensor time.").font(.caption).foregroundColor(.secondary)
                    }
                }
            }
            Text("Resolution, calibration, uncertainty, measurements, supported-detail verification and confidence maps are unavailable. Unresolved regions must not be treated as resolved. Display transforms never alter originals, and inspection keeps no record.").font(.caption).foregroundColor(.secondary)
        }.task(id:request){
            guard request>0,let item=source else{return}
            snapshot=nil;status="Inspecting stored bytes…"
            let result=await Task.detached(priority:.utility){try? store.inspectIntegrity(id:item.id,instrument:item.instrument)}.value
            guard !Task.isCancelled else{return}
            snapshot=result
            status=result == nil ? "Current-byte inspection unavailable." : "Current-byte fingerprint only; no trusted capture-time baseline."
        }
    }
}
#endif
