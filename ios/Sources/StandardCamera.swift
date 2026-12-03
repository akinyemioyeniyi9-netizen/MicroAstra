import Foundation
/// Camera validation switch, set per build configuration by MA_CAPTURE_VALIDATION_ENABLED in the Xcode
/// project and carried into Info.plist as MACaptureValidationEnabled. Fails closed: a missing key or any
/// value other than "YES" keeps the camera off. Release must stay NO until the B15 ledger authorises a
/// production release; Debug stays NO until it authorises camera activation
/// (validation/b15/check_restricted_readiness.py and the IPA/app inspectors enforce both).
let captureValidationEnabled = CaptureSwitch.enabled(Bundle.main.object(forInfoDictionaryKey: CaptureSwitch.infoKey))
enum CaptureSwitch {
    static let infoKey = "MACaptureValidationEnabled"
    static func enabled(_ value: Any?) -> Bool { (value as? String) == "YES" }
}
#if os(iOS)
import AVFoundation
import Combine
// Session operations serialised on a dedicated queue; presentation state on main.
final class StandardCamera:NSObject,ObservableObject,AVCapturePhotoCaptureDelegate {
    let session=AVCaptureSession()
    private let queue=DispatchQueue(label:"MicroAstra.standardCamera")
    private let output=AVCapturePhotoOutput()
    private var generation=0
    private var configured=false
    private var pending:((Data)->Void)?
    private var requestID:Int64?
    @Published private(set) var status="Camera not started."
    @Published private(set) var ready=false
    @Published private(set) var active=false
    @Published private(set) var starting=false
    override init(){
        super.init()
        NotificationCenter.default.addObserver(self,selector:#selector(interrupted(_:)),name:AVCaptureSession.wasInterruptedNotification,object:session)
        NotificationCenter.default.addObserver(self,selector:#selector(interrupted),name:AVCaptureSession.runtimeErrorNotification,object:session)
    }
    deinit{NotificationCenter.default.removeObserver(self)}
    @objc private func interrupted(_ note:Notification){DispatchQueue.main.async{[weak self] in self?.stop();self?.status="Camera interrupted. Reopen camera when available."}}
    func requestAndStart(allowed:Bool){
        guard captureValidationEnabled, allowed, !starting, !active else{status="Camera access restricted or already starting.";return}
        starting=true
        generation+=1;let token=generation
        status="Checking camera permission…"
        switch AVCaptureDevice.authorizationStatus(for:.video){
        case .authorized:start(token)
        case .notDetermined:AVCaptureDevice.requestAccess(for:.video){[weak self] granted in
            DispatchQueue.main.async{guard let self=self,self.generation==token else{return};if granted{self.start(token)}else{self.starting=false;self.status="Camera permission denied. Check system settings."}}
        }
        default:starting=false;status="Camera permission denied or restricted. Check system settings."
        }
    }
    private func start(_ token:Int){
        queue.async{[weak self] in
            guard let self=self else{return}
            if !self.configured{
                self.session.beginConfiguration()
                self.session.sessionPreset = .photo
                do{
                    guard let d=AVCaptureDevice.default(.builtInWideAngleCamera,for:.video,position:.back) else{throw CameraError.unavailable}
                    let input=try AVCaptureDeviceInput(device:d)
                    guard self.session.canAddInput(input),self.session.canAddOutput(self.output) else{throw CameraError.unavailable}
                    self.session.addInput(input);self.session.addOutput(self.output);self.configured=true
                    self.session.commitConfiguration()
                }catch{self.session.commitConfiguration();DispatchQueue.main.async{if self.generation==token{self.starting=false;self.status="Camera configuration unavailable."}};return}
            }
            self.session.startRunning()
            let running=self.session.isRunning
            DispatchQueue.main.async{
                guard self.generation==token else{return}
                self.starting=false;self.active=running;self.ready=running
                self.status=running ? "Live standard preview. Resolution not assessed." : "Camera failed to start."
            }
        }
    }
    func stop(){
        generation+=1;pending=nil;requestID=nil;ready=false;active=false;starting=false;status="Camera stopped."
        queue.async{[weak self] in self?.session.stopRunning()}
    }
    func capture(saved:@escaping(Data)->Void){
        guard captureValidationEnabled, active,ready,pending==nil else{return}
        pending=saved;ready=false;status="Capturing standard photo…"
        let token=generation
        guard output.availablePhotoCodecTypes.contains(.jpeg) else {pending=nil;ready=false;status="JPEG capture unsupported.";return}
        let settings=AVCapturePhotoSettings(format:[AVVideoCodecKey:AVVideoCodecType.jpeg])
        requestID=settings.uniqueID
        queue.async{[weak self] in guard let self=self else{return};self.output.capturePhoto(with:settings,delegate:self)}
        DispatchQueue.main.asyncAfter(deadline:.now()+10){[weak self] in
            guard let self=self,self.generation==token,self.requestID==settings.uniqueID,self.pending != nil else{return}
            self.stop();self.status="Capture timed out. Reopen camera."
        }
    }
    func photoOutput(_ output:AVCapturePhotoOutput,didFinishProcessingPhoto photo:AVCapturePhoto,error:Error?){
        let data=error == nil ? photo.fileDataRepresentation():nil
        let id=photo.resolvedSettings.uniqueID
        DispatchQueue.main.async{[weak self] in
            guard let self=self,self.requestID==id,let saved=self.pending else{return}
            self.pending=nil;self.requestID=nil;self.ready=self.active
            if let data=data{saved(data);self.status="Standard capture ready. Resolution not assessed."}
            else{self.status="Capture failed. Try again."}
        }
    }
    private enum CameraError:Error{case unavailable}
}
#endif
