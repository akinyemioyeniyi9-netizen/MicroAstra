#if os(iOS)
import SwiftUI
struct AstronomyPlanningPanel:View{
    @State private var plan=AstronomyPlan.initial
    @State private var operation=AstronomyOperation.nightCapture
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            Text("Offline planning only. No sky map, coordinates, object identification, image processing or live capture.").foregroundColor(.secondary)
            Picker("Research target (not an identified object)",selection:Binding(get:{plan.target},set:{plan=AstronomyPlan(target:$0) ?? .initial})){
                ForEach(AstronomyTarget.allCases){target in Text(target.rawValue).tag(target)}
            }.pickerStyle(.menu)
            Text(plan.limitations)
            if plan.target != .solar && plan.target != .unknown{
                Toggle("I am planning only safe non-solar observations.",isOn:Binding(get:{plan.acknowledged},set:{plan=AstronomyPlan(target:plan.target,frames:plan.frames,acknowledged:$0) ?? .initial}))
            }
            if plan.eligibleForPlanning{
                Stepper(value:Binding(get:{plan.frames},set:{plan=AstronomyPlan(target:plan.target,frames:$0,acknowledged:plan.acknowledged) ?? plan}),in:1...AdvancedCapturePlan.maxResearchFrames){
                    VStack(alignment:.leading,spacing:2){
                        Text("Research exposures: \(plan.frames)")
                        Text("Planning value, not a supported camera capability").font(.caption).foregroundColor(.secondary)
                    }
                }.frame(minHeight:44)
                Picker("Research operation",selection:$operation){ForEach(AstronomyOperation.allCases){op in Text(op.rawValue).tag(op)}}.pickerStyle(.menu)
                SectionLabel(text:"Evidence required · not verified")
                ForEach(AstronomyReadiness.requirements(operation),id:\.self){item in Text("• "+item)}
                Text("Computational tracking means image-domain research, not motorised pointing. No angular measurements without validated camera geometry and orientation.")
                Button{}label:{Label("Run astronomy operation (restricted)",systemImage:"lock.fill").frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.bordered).disabled(!AstronomyReadiness.available(operation))
            }else{Text("Non-solar planning acknowledgement and a permitted target are required.")}
            Button("Reset astronomy plan"){plan = .initial;operation = .nightCapture}.frame(minHeight:44)
            Text("Temporary plan only. No location, sensor readings, coordinates, original images or observations collected or saved.").font(.caption).foregroundColor(.secondary)
        }
    }
}
#endif
