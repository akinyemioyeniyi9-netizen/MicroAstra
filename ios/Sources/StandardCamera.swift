import Foundation
/// Camera validation switch, set per build configuration by MA_CAPTURE_VALIDATION_ENABLED in the Xcode
/// project and carried into Info.plist as MACaptureValidationEnabled. Fails closed: a missing key or any
/// value other than "YES" keeps the camera off. Release must stay NO until the B15 ledger authorises a
/// production release; Debug is YES only while the ledger carries the Sponsor's development-camera record
/// (validation/b15/check_restricted_readiness.py and the IPA/app inspectors enforce both).
let captureValidationEnabled = CaptureSwitch.enabled(Bundle.main.object(forInfoDictionaryKey: CaptureSwitch.infoKey))
enum CaptureSwitch {
    static let infoKey = "MACaptureValidationEnabled"
    static func enabled(_ value: Any?) -> Bool { (value as? String) == "YES" }
}
#if os(iOS)
import AVFoundation
import Combine
import UIKit

/// AVFoundation session for the Microscope and Telescope: rear lens chosen by LensChoice, live preview, and a burst
/// of standard JPEG originals for the shared engine. Session work runs on a private queue; published state changes
/// on the main queue. No RAW, no manual exposure, no image enhancement, no upload. Starting is refused unless the
/// build enables the camera (captureValidationEnabled) and permission is granted. Mirrors Android BurstCamera.kt.
final class BurstCamera: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "MicroAstra.burstCamera")
    private let output = AVCapturePhotoOutput()
    // Queue-only state.
    private var input: AVCaptureDeviceInput?
    // Main-only state.
    private var generation = 0
    private var collected: [Data] = []
    private var requested = 0
    private var pendingID: Int64?
    private var timeout: DispatchWorkItem?
    private var lensLabel = "Rear lens"
    /// Called on main with the JPEG originals and the lens label when a burst completes.
    var onBurst: (([Data], String) -> Void)?

    @Published private(set) var status = "Camera not started."
    @Published private(set) var ready = false
    @Published private(set) var active = false
    @Published private(set) var starting = false
    @Published private(set) var lens: String?
    @Published private(set) var zoomSteps: [Double] = [1]
    @Published private(set) var zoom: Double = 1
    @Published private(set) var captured = 0
    @Published private(set) var capturing = 0

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted(_:)), name: AVCaptureSession.wasInterruptedNotification, object: session)
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted(_:)), name: AVCaptureSession.runtimeErrorNotification, object: session)
    }
    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func interrupted(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.stop()
            self?.status = "Camera interrupted. Open it again when available."
        }
    }

    /// Rear lenses as LensInfo. AVFoundation does not report a physical focal length, so the 35 mm-equivalent value
    /// from the field of view is used only to order lenses; the provenance label is the system lens name.
    private static func rearLenses() -> [(LensInfo, AVCaptureDevice)] {
        let types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera]
        let devices = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .back).devices
        return devices.map { d in
            let fov = Double(d.activeFormat.videoFieldOfView)
            let equivalent = fov > 0 && fov < 180 ? Float(18 / tan(fov * .pi / 360)) : 0
            let focus = LensChoice.closestFocus(millimetres: Float(d.minimumFocusDistance))
            return (LensInfo(id: d.uniqueID, focalLengthMm: equivalent, closestFocusMetres: focus), d)
        }
    }

    func start(_ instrument: Instrument, allowed: Bool) {
        guard captureValidationEnabled, allowed, !starting, !active else {
            status = captureValidationEnabled ? "Camera is already starting." : "Camera is off in this build."
            return
        }
        starting = true
        generation += 1
        let token = generation
        status = "Checking camera permission…"
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configure(instrument, token)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, self.generation == token else { return }
                    if granted { self.configure(instrument, token) } else { self.starting = false; self.status = "Camera permission was not granted. You can allow it in Settings." }
                }
            }
        default:
            starting = false
            status = "Camera permission is off. You can allow it in Settings."
        }
    }

    private func configure(_ instrument: Instrument, _ token: Int) {
        let orientation = Self.interfaceOrientation()
        queue.async { [weak self] in
            guard let self else { return }
            let lenses = Self.rearLenses()
            guard let chosen = LensChoice.choose(instrument, lenses.map { $0.0 }), let device = lenses.first(where: { $0.0.id == chosen.id })?.1 else {
                DispatchQueue.main.async { if self.generation == token { self.starting = false; self.status = "No rear camera is available." } }
                return
            }
            self.session.beginConfiguration()
            self.session.sessionPreset = .photo
            if let old = self.input { self.session.removeInput(old); self.input = nil }
            do {
                let input = try AVCaptureDeviceInput(device: device)
                guard self.session.canAddInput(input) else { throw CameraError.unavailable }
                self.session.addInput(input)
                self.input = input
                if !self.session.outputs.contains(self.output) {
                    guard self.session.canAddOutput(self.output) else { throw CameraError.unavailable }
                    self.session.addOutput(self.output)
                }
                if let c = self.output.connection(with: .video), c.isVideoOrientationSupported { c.videoOrientation = orientation }
                self.session.commitConfiguration()
            } catch {
                self.session.commitConfiguration()
                DispatchQueue.main.async { if self.generation == token { self.starting = false; self.status = "Camera configuration failed." } }
                return
            }
            if (try? device.lockForConfiguration()) != nil {
                if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
                device.videoZoomFactor = 1
                device.unlockForConfiguration()
            }
            let steps: [Double] = device.maxAvailableVideoZoomFactor >= 2 ? [1, 2] : [1]
            self.session.startRunning()
            let running = self.session.isRunning
            DispatchQueue.main.async {
                guard self.generation == token else { return }
                self.starting = false
                self.active = running
                self.ready = running
                self.lensLabel = "Rear lens · \(device.localizedName)"
                self.lens = self.lensLabel
                self.zoomSteps = steps
                self.zoom = 1
                self.status = running ? "Live preview. Nothing is saved until you capture." : "Camera failed to start."
            }
        }
    }

    /// Digital zoom on the chosen lens (1x or 2x). Applies to preview and capture alike.
    func setZoom(_ value: Double) {
        let z = min(max(value, 1), 2)
        zoom = z
        queue.async { [weak self] in
            guard let device = self?.input?.device, (try? device.lockForConfiguration()) != nil else { return }
            device.videoZoomFactor = CGFloat(min(z, Double(device.maxAvailableVideoZoomFactor)))
            device.unlockForConfiguration()
        }
    }

    func stop() {
        generation += 1
        timeout?.cancel(); timeout = nil
        collected = []; requested = 0; pendingID = nil; captured = 0; capturing = 0
        ready = false; active = false; starting = false
        status = "Camera stopped."
        queue.async { [weak self] in self?.session.stopRunning() }
    }

    /// Captures `count` standard JPEG originals one after another; frames arrive through `onBurst`.
    func capture(_ count: Int) {
        guard captureValidationEnabled, active, ready, requested == 0, count >= 1 else { return }
        guard output.availablePhotoCodecTypes.contains(.jpeg) else { status = "JPEG capture is not supported."; return }
        let token = generation
        collected = []
        requested = count
        captured = 0
        capturing = count
        ready = false
        status = "Hold steady…"
        let orientation = Self.interfaceOrientation()
        queue.async { [weak self] in
            if let c = self?.output.connection(with: .video), c.isVideoOrientationSupported { c.videoOrientation = orientation }
        }
        let limit = DispatchWorkItem { [weak self] in
            guard let self, self.generation == token, self.requested > 0 else { return }
            self.abort("Capture timed out. Try again.")
        }
        timeout = limit
        DispatchQueue.main.asyncAfter(deadline: .now() + 10 + 2 * Double(count), execute: limit)
        next(token)
    }

    private func next(_ token: Int) {
        let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
        settings.photoQualityPrioritization = .speed
        pendingID = settings.uniqueID
        queue.async { [weak self] in
            guard let self else { return }
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }

    private func abort(_ message: String) {
        timeout?.cancel(); timeout = nil
        collected = []; requested = 0; pendingID = nil; captured = 0; capturing = 0
        ready = active
        status = message
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        let id = photo.resolvedSettings.uniqueID
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pendingID == id, self.requested > 0 else { return }
            guard let data else { self.abort("A frame failed to capture. Try again."); return }
            self.collected.append(data)
            self.captured = self.collected.count
            if self.collected.count >= self.requested {
                let frames = self.collected
                self.timeout?.cancel(); self.timeout = nil
                self.collected = []; self.requested = 0; self.pendingID = nil; self.capturing = 0
                self.ready = self.active
                self.status = "Live preview. Nothing is saved until you capture."
                self.onBurst?(frames, self.lensLabel)
            } else {
                self.next(self.generation)
            }
        }
    }

    static func interfaceOrientation() -> AVCaptureVideoOrientation {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        switch scene?.interfaceOrientation {
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        case .portraitUpsideDown: return .portraitUpsideDown
        default: return .portrait
        }
    }

    private enum CameraError: Error { case unavailable }
}
#endif
