#if os(iOS)
import SwiftUI
import AVFoundation
import CoreMotion

private struct DeviceReport {
    let cameras:[CameraProfile];let accelerometer:Reported;let gyroscope:Reported
    static func inspect()->DeviceReport{
        let discovery=AVCaptureDevice.DiscoverySession(deviceTypes:[.builtInWideAngleCamera,.builtInUltraWideCamera,.builtInTelephotoCamera],mediaType:.video,position:.back)
        let cameras=discovery.devices.enumerated().map{ index,d -> CameraProfile in
            let f=d.activeFormat
            let manual=d.isExposureModeSupported(.custom)
            let focus=d.isLockingFocusWithCustomLensPositionSupported ? NumericRange(min:0,max:1):nil
            // RAW, JPEG and burst require an actually configured photo output; do not infer from model or format.
            return CameraProfile(id:d.uniqueID,label:"Rear camera \(index+1)",jpeg:.unknown,raw:.unknown,burst:.unknown,
                focus:focus,focusUnit:"normalised lens position (not a distance)",
                iso:manual ? NumericRange(min:Double(f.minISO),max:Double(f.maxISO)):nil,
                exposureNs:manual ? NumericRange(min:CMTimeGetSeconds(f.minExposureDuration)*1e9,max:CMTimeGetSeconds(f.maxExposureDuration)*1e9):nil,
                focalLengthsMm:[])
        }
        let motion=CMMotionManager()
        return DeviceReport(cameras:cameras,accelerometer:motion.isAccelerometerAvailable ? .reported:.notReported,gyroscope:motion.isGyroAvailable ? .reported:.notReported)
    }
}
struct AdvancedControlsView:View{
    @State private var report:DeviceReport?
    @State private var selected:String?
    @State private var preferRaw=false
    @State private var burst="1"
    @State private var focus=""
    @State private var iso=""
    @State private var exposure=""
    private func reset(){preferRaw=false;burst="1";focus="";iso="";exposure=""}
    var body:some View{
        Section("Advanced capture planning"){
            Text("Read-only inventory. No camera session, sensor sampling or scientific capture is activated. Reported support is not tested support.")
            Button("Inspect device capabilities"){let r=DeviceReport.inspect();report=r;selected=r.cameras.first?.id;reset()}.frame(minHeight:44)
            if let r=report{
                Text("Accelerometer: \(r.accelerometer.rawValue); gyroscope: \(r.gyroscope.rawValue)")
                if r.cameras.isEmpty{Text("No rear camera capabilities available.")}
                ForEach(r.cameras){p in Button((selected==p.id ? "Selected: ":"")+p.label){selected=p.id;reset()}.frame(minHeight:44)}
                if let p=r.cameras.first(where:{$0.id==selected}){
                    Text("Original JPEG: \(p.jpeg.rawValue); RAW: \(p.raw.rawValue); burst: \(p.burst.rawValue)")
                    Text("Original format and burst require a validated photo session.")
                    Toggle("Prefer RAW where confirmed",isOn:$preferRaw)
                    TextField("Requested frames (1–8)",text:$burst).keyboardType(.numberPad)
                    if let f=p.focus{Text("Focus range \(f.min) to \(f.max) \(p.focusUnit)");TextField("Manual focus, blank for auto",text:$focus).keyboardType(.decimalPad)}
                    if let i=p.iso{Text("ISO \(i.min) to \(i.max)");TextField("Manual ISO, blank for auto",text:$iso).keyboardType(.decimalPad)}
                    if let e=p.exposureNs{Text("Exposure \(e.min) to \(e.max) ns");TextField("Exposure ns, blank for auto",text:$exposure).keyboardType(.decimalPad)}
                    if let count=Int(burst),![focus,iso,exposure].contains(where:{!$0.isEmpty && Double($0)==nil}){
                        let result=AdvancedCapturePlan.review(p,CaptureRequestPlan(cameraId:p.id,preferRaw:preferRaw,frames:count,focus:Double(focus),iso:Double(iso),exposureNs:Double(exposure)))
                        Text(result.valid ? "Plan structurally valid; not approved for capture.":"Plan requires correction.")
                        Text("Proposed original format: \(result.format?.rawValue ?? "unavailable")")
                        ForEach(Array((result.issues+result.notes).enumerated()),id:\.offset){entry in Text(entry.element)}
                    }else{Text("Enter valid numeric values.")}
                    Button("Advanced capture restricted"){}.disabled(true).frame(minHeight:44)
                }
            }
        }
    }
}
#endif
