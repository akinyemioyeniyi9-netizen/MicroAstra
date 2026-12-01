import Foundation
enum AstronomyTarget:String,CaseIterable,Identifiable{
    case moon="Moon",starField="Star field",saturnRings="Saturn's rings",galaxy="Distant galaxy",solar="Sun",unknown="Unknown"
    var id:String{rawValue}
}
enum AstronomyOperation:String,CaseIterable,Identifiable{
    case nightCapture="Night imaging",exposureStack="Exposure stacking",luckyImaging="Lucky imaging",starAlignment="Star alignment",skyMapping="Sky mapping",identification="Planet / constellation identification",tracking="Computational tracking",angularMeasurement="Angular measurement",lunarImaging="Lunar imaging",blurCorrection="Atmospheric blur correction",signalAccumulation="Adaptive signal accumulation"
    var id:String{rawValue}
}
struct AstronomyPlan{
    let target:AstronomyTarget;let frames:Int;let acknowledged:Bool
    init?(target:AstronomyTarget = .unknown,frames:Int=1,acknowledged:Bool=false){
        guard (1...AdvancedCapturePlan.maxResearchFrames).contains(frames) else{return nil}
        self.target=target;self.frames=frames;self.acknowledged=acknowledged
    }
    static let initial=AstronomyPlan()!
    var eligibleForPlanning:Bool{acknowledged && [.moon,.starField,.saturnRings,.galaxy].contains(target)}
    var limitations:String{
        switch target{
        case .moon:return "Lunar detail and actual optical resolution require device verification."
        case .starField:return "Point detection, alignment and identification require trusted references and validated capture."
        case .saturnRings:return "Saturn's rings are generally not resolvable with unaided smartphone optics; no resolution promised."
        case .galaxy:return "Detailed distant galaxies are not reliably resolvable with unaided smartphone optics."
        case .solar:return "Solar observation excluded. Warnings do not provide physical protection."
        case .unknown:return "Unknown target: observation planning unavailable."
        }
    }
}
enum AstronomyReadiness{
    static func requirements(_ op:AstronomyOperation)->[String]{
        let common=["Validated device and original provenance","Safe non-solar conditions"]
        switch op{
        case .nightCapture,.lunarImaging:return common+["Matched single-exposure originals","Device-specific optical and exposure evidence"]
        case .exposureStack,.luckyImaging,.signalAccumulation:return common+["Independent aligned exposures","Matched single-exposure baseline","Noise, artifacts and uncertainty"]
        case .starAlignment,.skyMapping,.identification,.tracking:return common+["Trusted astronomical reference and time","Validated orientation and intrinsics","Alignment residuals and uncertainty"]
        case .angularMeasurement:return common+["Calibrated camera intrinsics and orientation","Known angular reference","Measurement uncertainty"]
        case .blurCorrection:return common+["Recoverable blur evidence","Independent reference","Artifacts and uncertainty"]
        }
    }
    static func available(_ op:AstronomyOperation)->Bool{
        switch op{case .nightCapture,.exposureStack,.luckyImaging,.starAlignment,.skyMapping,.identification,.tracking,.angularMeasurement,.lunarImaging,.blurCorrection,.signalAccumulation:return false}
    }
}
