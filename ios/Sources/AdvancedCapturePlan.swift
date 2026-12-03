import Foundation
enum Reported:String { case reported="REPORTED", notReported="NOT_REPORTED", unknown="UNKNOWN" }
enum OriginalFormat:String { case jpeg="JPEG", dng="DNG" }
struct NumericRange {
    let min:Double;let max:Double
    init?(min:Double,max:Double){guard min.isFinite,max.isFinite,min>=0,max>=min else{return nil};self.min=min;self.max=max}
    func contains(_ x:Double)->Bool{x.isFinite && x>=min && x<=max}
}
struct CameraProfile:Identifiable {
    let id:String;let label:String;let jpeg:Reported;let raw:Reported;let burst:Reported
    let focus:NumericRange?;let focusUnit:String;let iso:NumericRange?;let exposureNs:NumericRange?
    let focalLengthsMm:[Double]
}
struct CaptureRequestPlan {
    let cameraId:String;var preferRaw=false;var frames=1
    var focus:Double?=nil;var iso:Double?=nil;var exposureNs:Double?=nil
}
struct PlanReview {
    let format:OriginalFormat?;let issues:[String];let notes:[String]
    var valid:Bool{format != nil && issues.isEmpty}
}
enum AdvancedCapturePlan {
    static let maxResearchFrames=8
    static func review(_ p:CameraProfile,_ q:CaptureRequestPlan)->PlanReview{
        var issues:[String]=[];var notes:[String]=[]
        if q.cameraId != p.id{issues.append("Selected lens is unavailable.")}
        if !(1...maxResearchFrames).contains(q.frames){issues.append("Frame count outside provisional research budget.")}
        if q.frames>1 && p.burst != .reported{issues.append("Burst capability is not reported; select one frame.")}
        if let v=q.focus,p.focus?.contains(v) != true{issues.append("Manual focus unavailable or outside reported range.")}
        if (q.iso==nil) != (q.exposureNs==nil){issues.append("Supply both ISO and exposure, or use automatic exposure.")}
        // Whole-number ISO and nanoseconds only, as on Android (shared/conformance/app_logic.json).
        if let v=q.iso, p.iso?.contains(v) != true || v<=0 || v.rounded() != v{issues.append("ISO unavailable or outside reported integer range.")}
        if let v=q.exposureNs, p.exposureNs?.contains(v) != true || v<=0 || v.rounded() != v{issues.append("Exposure unavailable or outside reported range.")}
        let format:OriginalFormat? = q.preferRaw && p.raw == .reported ? .dng : (p.jpeg == .reported ? .jpeg:nil)
        if q.preferRaw && format == .jpeg{notes.append("RAW not confirmed; proposed fallback is original processed JPEG, not RAW.")}
        if format==nil{issues.append("No supported original format reported.")}
        if q.frames>1{notes.append("Stream combination, timing and memory budget still require device validation.")}
        return PlanReview(format:format,issues:issues,notes:notes)
    }
}
struct FrameProvenance {
    let cameraId:String;let format:OriginalFormat;let width:Int;let height:Int
    let sensorTimestampNs:Int64?;let exposureNs:Int64?;let iso:Double?;let focus:Double?
    let focusUnit:String;let focalLengthMm:Double?;let clockDomain:String;let frameIndex:Int;let frameCount:Int
    var valid:Bool{
        !cameraId.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && width>0 && height>0 && !clockDomain.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
        (sensorTimestampNs.map{$0>=0} ?? true) && (exposureNs.map{$0>0} ?? true) &&
        (iso.map{$0.isFinite && $0>0} ?? true) && (focus.map{$0.isFinite && $0>=0 && !focusUnit.isEmpty} ?? true) &&
        (focalLengthMm.map{$0.isFinite && $0>0} ?? true) && (1...AdvancedCapturePlan.maxResearchFrames).contains(frameCount) && frameIndex>=0 && frameIndex<frameCount
    }
}
