#if os(iOS)
import SwiftUI
struct AstronomyPlanningPanel:View{
    @State private var plan=AstronomyPlan.initial
    @State private var operation=AstronomyOperation.nightCapture
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            Text("Advanced astronomy research planner").font(.title2)
            Text("Offline planning only. No sky map, coordinates, object identification, image processing or live capture. Never observe the Sun; software warnings do not provide physical protection.")
            Picker("Research target (not an identified object)",selection:Binding(get:{plan.target},set:{plan=AstronomyPlan(target:$0) ?? .initial})){
                ForEach(AstronomyTarget.allCases){target in Text(target.rawValue).tag(target)}
            }
            Text(plan.limitations)
            if plan.target != .solar && plan.target != .unknown{
                Toggle("I am planning only safe non-solar observations.",isOn:Binding(get:{plan.acknowledged},set:{plan=AstronomyPlan(target:plan.target,frames:plan.frames,acknowledged:$0) ?? .initial}))
            }
            if plan.eligibleForPlanning{
                Text("Proposed research exposure count: \(plan.frames) (not a supported camera capability)")
                HStack{
                    Button("Fewer"){plan=AstronomyPlan(target:plan.target,frames:plan.frames-1,acknowledged:plan.acknowledged) ?? plan}.disabled(plan.frames<=1).frame(minHeight:44)
                    Button("More"){plan=AstronomyPlan(target:plan.target,frames:plan.frames+1,acknowledged:plan.acknowledged) ?? plan}.disabled(plan.frames>=AdvancedCapturePlan.maxResearchFrames).frame(minHeight:44)
                }
                Picker("Research operation",selection:$operation){ForEach(AstronomyOperation.allCases){op in Text(op.rawValue).tag(op)}}
                Text("Evidence required (not verified):").font(.headline)
                ForEach(AstronomyReadiness.requirements(operation),id:\.self){item in Text("• "+item)}
                Text("Computational tracking means image-domain research, not motorised pointing. No angular measurements without validated camera geometry and orientation.")
                Button("Run astronomy operation (restricted)"){}.disabled(!AstronomyReadiness.available(operation)).frame(minHeight:44)
            }else{Text("Non-solar planning acknowledgement and a permitted target are required.")}
            Button("Reset astronomy plan"){plan = .initial;operation = .nightCapture}.frame(minHeight:44)
            Text("Temporary plan only. No location, sensor readings, coordinates, original images or observations collected or saved by this planner.")
        }
    }
}
#endif
