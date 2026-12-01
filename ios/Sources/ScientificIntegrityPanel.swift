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
            Text("Scientific integrity").font(.headline)
            Text(ScientificIntegrity.origin(selected:source != nil).rawValue)
            Text("Captured, reconstructed, inferred and external reference imagery are distinct categories. This viewer does not establish capture authenticity or produce reconstructed, inferred or reference observations.")
            if source != nil{
                Button("Inspect current original bytes"){request+=1}.frame(minHeight:44)
                if !status.isEmpty{Text(status)}
                if let value=snapshot{
                    Text("Stored byte count: \(value.length)")
                    Text("SHA-256: \(value.sha256)").textSelection(.enabled)
                    Text("Stored timestamp (epoch ms): \(value.createdMillis); not a verified sensor time.")
                }
            }
            Text("Resolution, calibration, uncertainty, measurements, supported-detail verification and confidence maps are unavailable. Unresolved regions must not be treated as resolved.")
            Text("Display-only transforms do not alter originals. Inspection creates no persistent fingerprint or audit record. Original deletion remains available.")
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
