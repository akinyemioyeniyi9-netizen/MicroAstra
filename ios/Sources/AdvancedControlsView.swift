#if os(iOS)
import SwiftUI
import UIKit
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
        VStack(alignment:.leading,spacing:10){
            Text("Read-only inventory. No camera session, sensor sampling or scientific capture is activated. Reported support is not tested support.").foregroundColor(.secondary)
            Button{let r=DeviceReport.inspect();report=r;selected=r.cameras.first?.id;reset()}label:{Label("Inspect device capabilities",systemImage:"magnifyingglass").frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.bordered)
            if let r=report{
                HStack(spacing:6){
                    StatusChip(text:"Accelerometer \(r.accelerometer.rawValue)")
                    StatusChip(text:"Gyroscope \(r.gyroscope.rawValue)")
                }
                if r.cameras.isEmpty{Text("No rear camera capabilities available.")}
                else{
                    Picker("Camera",selection:Binding(get:{selected ?? r.cameras[0].id},set:{selected=$0;reset()})){
                        ForEach(r.cameras){p in Text(p.label).tag(p.id)}
                    }.pickerStyle(.segmented)
                }
                if let p=r.cameras.first(where:{$0.id==selected}){
                    Text("JPEG \(p.jpeg.rawValue) · RAW \(p.raw.rawValue) · burst \(p.burst.rawValue). Original format and burst require a validated photo session.").foregroundColor(.secondary)
                    Toggle("Prefer RAW where confirmed",isOn:$preferRaw)
                    field("Requested frames (1–8)",$burst,.numberPad,nil)
                    if let f=p.focus{field("Manual focus, blank for auto",$focus,.decimalPad,"Focus \(f.min.formatted(.number.precision(.fractionLength(0...2)))) to \(f.max.formatted(.number.precision(.fractionLength(0...2)))) · \(p.focusUnit)")}
                    if let i=p.iso{field("Manual ISO, blank for auto",$iso,.decimalPad,"\(InstrumentFormat.iso(i.min)) to \(Int(i.max.rounded()))")}
                    if let e=p.exposureNs{field("Exposure ns, blank for auto",$exposure,.decimalPad,"Exposure \(InstrumentFormat.exposure(ns:e.min)) to \(InstrumentFormat.exposure(ns:e.max))")}
                    if let count=Int(burst),![focus,iso,exposure].contains(where:{!$0.isEmpty && Double($0)==nil}){
                        let result=AdvancedCapturePlan.review(p,CaptureRequestPlan(cameraId:p.id,preferRaw:preferRaw,frames:count,focus:Double(focus),iso:Double(iso),exposureNs:Double(exposure)))
                        HStack(spacing:6){
                            StatusChip(text:result.valid ? "Structurally valid":"Needs correction",tone:result.valid ? .micro:.caution)
                            StatusChip(text:"Format \(result.format?.rawValue ?? "unavailable")")
                        }
                        if result.valid{Text("Not approved for capture.").foregroundColor(.secondary)}
                        ForEach(Array((result.issues+result.notes).enumerated()),id:\.offset){entry in Text("• "+entry.element)}
                    }else{Text("Enter valid numeric values.")}
                    Button{}label:{Label("Advanced capture restricted",systemImage:"lock.fill").frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.bordered).disabled(true)
                }
            }
        }
    }
    @ViewBuilder private func field(_ prompt:String,_ text:Binding<String>,_ keyboard:UIKeyboardType,_ caption:String?)->some View{
        VStack(alignment:.leading,spacing:4){
            if let caption{Text(caption).font(.caption).foregroundColor(.secondary)}
            TextField(prompt,text:text).keyboardType(keyboard).textFieldStyle(.roundedBorder).frame(minHeight:44)
        }
    }
}
#endif
