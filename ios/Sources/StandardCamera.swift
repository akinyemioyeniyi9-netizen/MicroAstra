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
final class BurstCamera: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate, AVCaptureFileOutputRecordingDelegate {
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
    private var cameraID = ""
    private var fieldOfView: Double?
    /// Per-frame lens position (0...1) and zoom read as each photo is taken, keyed by photo settings id (B20).
    private var frameLens: [Int64: (Float, Float)] = [:]
    private var frameIDs: [Int64] = []
    private var sweep: [Float]?
    /// Called on main with the JPEG originals, the lens label and the burst's optical geometry when a burst completes.
    var onBurst: (([Data], String, CaptureGeometry?) -> Void)?

    @Published private(set) var status = "Camera not started."
    @Published private(set) var ready = false
    @Published private(set) var active = false
    @Published private(set) var starting = false
    @Published private(set) var lens: String?
    @Published private(set) var zoomSteps: [Double] = [1]
    @Published private(set) var zoom: Double = 1
    @Published private(set) var captured = 0
    @Published private(set) var capturing = 0

    // B24 microscope video. Queue-only:
    private var movieOutput: AVCaptureMovieFileOutput?
    // Main-only:
    private var videoJob: VideoJob?
    private var stopRequested = false
    /// When the recording in progress started, for the elapsed clock; nil when not recording.
    @Published private(set) var recordingSince: Date?
    @Published private(set) var recordingLimit = 0
    /// Called on main when a recording ends, whether or not it produced a usable file.
    var onVideo: ((VideoOutcome) -> Void)?

    /// B24: what the recorder was asked for and how it ended; duration and size are read from the file afterwards.
    struct VideoOutcome {
        let file: URL
        let width: Int
        let height: Int
        let bitsPerSecondBudget: Int64
        let allowedSeconds: Int
        let stop: VideoStop
        let recorded: Bool
    }
    private struct VideoJob { let width: Int; let height: Int; let budget: Int64; let allowed: Int }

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
            let reported = Double(device.activeFormat.videoFieldOfView)
            let fov: Double? = reported > 0 && reported < 180 ? reported : nil
            self.session.startRunning()
            let running = self.session.isRunning
            DispatchQueue.main.async {
                guard self.generation == token else { return }
                self.starting = false
                self.active = running
                self.ready = running
                self.lensLabel = "Rear lens · \(device.localizedName)"
                self.cameraID = device.uniqueID
                self.fieldOfView = fov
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
        if videoJob != nil { queue.async { [weak self] in self?.movieOutput?.stopRecording() } }
        generation += 1
        timeout?.cancel(); timeout = nil
        collected = []; requested = 0; pendingID = nil; captured = 0; capturing = 0
        frameLens = [:]; frameIDs = []; sweep = nil
        ready = false; active = false; starting = false
        status = "Camera stopped."
        queue.async { [weak self] in self?.session.stopRunning() }
    }

    /// Captures `count` standard JPEG originals one after another; frames arrive through `onBurst`. With
    /// `lensPositions` (one per frame, 0...1, 0 = nearest, 1 = farthest) each frame is taken with focus locked at that position, for
    /// focus stacking; otherwise focus stays continuous.
    func capture(_ count: Int, lensPositions: [Float]? = nil) {
        guard captureValidationEnabled, active, ready, requested == 0, count >= 1 else { return }
        guard output.availablePhotoCodecTypes.contains(.jpeg) else { status = "JPEG capture is not supported."; return }
        let token = generation
        collected = []
        frameLens = [:]; frameIDs = []
        sweep = lensPositions?.count == count ? lensPositions!.map { min(max($0, 0), 1) } : nil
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

    /// B21: captures `count` frames across a short locked-focus sweep centred on the current lens position
    /// (FocusSweep.around, 0.08 of the lens travel either side), for focus stacking. Refused with a message when the
    /// lens cannot lock focus at a chosen position.
    func captureFocusSweep(_ count: Int) {
        guard captureValidationEnabled, active, ready, requested == 0 else { return }
        queue.async { [weak self] in
            guard let self else { return }
            let device = self.input?.device
            let supported = device?.isLockingFocusWithCustomLensPositionSupported ?? false
            let centre = Double(device?.lensPosition ?? 0.5)
            let sweep = supported ? FocusSweep.around(centre: centre, nearest: 0, farthest: 1, halfWidth: 0.08, count: count) : []
            DispatchQueue.main.async {
                guard sweep.count == count else {
                    self.status = "This lens cannot be focused manually, so a focus sweep is not possible. Use Stack instead."
                    return
                }
                self.capture(count, lensPositions: sweep.map { Float($0) })
            }
        }
    }

    private func next(_ token: Int) {
        let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
        settings.photoQualityPrioritization = .speed
        pendingID = settings.uniqueID
        frameIDs.append(settings.uniqueID)
        let position = sweep.flatMap { collected.count < $0.count ? $0[collected.count] : nil }
        queue.async { [weak self] in
            guard let self else { return }
            guard let position, let device = self.input?.device, device.isLockingFocusWithCustomLensPositionSupported,
                  (try? device.lockForConfiguration()) != nil else {
                self.output.capturePhoto(with: settings, delegate: self)
                return
            }
            device.setFocusModeLocked(lensPosition: position) { [weak self] _ in
                guard let self else { return }
                self.queue.async { self.output.capturePhoto(with: settings, delegate: self) }
            }
            device.unlockForConfiguration()
        }
    }

    /// Returns focus to continuous after a sweep.
    private func resumeAutoFocus() {
        queue.async { [weak self] in
            guard let device = self?.input?.device, (try? device.lockForConfiguration()) != nil else { return }
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            device.unlockForConfiguration()
        }
    }

    /// Records the lens position and zoom at the moment each photo is taken.
    func photoOutput(_ output: AVCapturePhotoOutput, willCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) {
        let id = resolvedSettings.uniqueID
        queue.async { [weak self] in
            guard let device = self?.input?.device else { return }
            let values = (device.lensPosition, Float(device.videoZoomFactor))
            DispatchQueue.main.async { self?.frameLens[id] = values }
        }
    }

    /// Geometry of the frames collected so far: lens position as percent of travel (0 = nearest, 100 = farthest).
    private func burstGeometry() -> CaptureGeometry? {
        guard !cameraID.isEmpty else { return nil }
        let values = frameIDs.prefix(collected.count).map { frameLens[$0] }
        let applied = values.compactMap { $0?.1 }.first ?? Float(self.zoom)
        return CaptureGeometry(cameraId: cameraID, zoom: applied, focus: values.map { $0.map { $0.0 * 100 } }, nearestFocus: 0,
                               focusUnit: CaptureGeometry.lensPositionPercent, fieldOfViewDeg: fieldOfView)
    }

    private func abort(_ message: String) {
        timeout?.cancel(); timeout = nil
        if sweep != nil { resumeAutoFocus() }
        collected = []; requested = 0; pendingID = nil; captured = 0; capturing = 0
        frameLens = [:]; frameIDs = []; sweep = nil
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
                let geometry = self.burstGeometry()
                if self.sweep != nil { self.resumeAutoFocus() }
                self.frameLens = [:]; self.frameIDs = []; self.sweep = nil
                self.timeout?.cancel(); self.timeout = nil
                self.collected = []; self.requested = 0; self.pendingID = nil; self.capturing = 0
                self.ready = self.active
                self.status = "Live preview. Nothing is saved until you capture."
                self.onBurst?(frames, self.lensLabel, geometry)
            } else {
                self.next(self.generation)
            }
        }
    }

    /// B24: records video into `url` (H.264 in a QuickTime file) on the open lens with continuous autofocus. No audio
    /// input is ever added, so the file has no audio track and microphone permission is never needed. The recording
    /// stops at the duration VideoPolicy allows for `freeBytes` (at most 60 s, keeping 500 MB free), on `stopVideo`,
    /// or if the camera stops. AVFoundation chooses the encoder bit rate here, so the storage budget assumes the
    /// highest rate VideoPlan allows.
    /// Returns false, with `status` saying why, when the recording is refused before it starts; otherwise `onVideo`
    /// always reports how it ended.
    @discardableResult
    func startVideo(to url: URL, freeBytes: Int64) -> Bool {
        guard captureValidationEnabled, active, ready, requested == 0, videoJob == nil else { return false }
        let budget = VideoPlan.maxBitsPerSecond
        let allowed = VideoPolicy.allowedSeconds(bitsPerSecond: budget, freeBytes: freeBytes)
        guard VideoPlan.canStart(allowedSeconds: allowed) else {
            status = "Not enough free storage to record. MicroAstra keeps 500 MB free for your device."
            return false
        }
        let token = generation
        ready = false
        stopRequested = false
        status = "Starting video…"
        let orientation = Self.interfaceOrientation()
        queue.async { [weak self] in
            guard let self else { return }
            let movie = AVCaptureMovieFileOutput()
            self.session.beginConfiguration()
            self.session.sessionPreset = self.session.canSetSessionPreset(.hd1920x1080) ? .hd1920x1080 : .high
            guard self.session.canAddOutput(movie), let device = self.input?.device else {
                self.session.sessionPreset = .photo
                self.session.commitConfiguration()
                DispatchQueue.main.async {
                    if self.generation == token { self.ready = self.active; self.status = "Video recording is not available on this camera." }
                    self.onVideo?(VideoOutcome(file: url, width: 0, height: 0, bitsPerSecondBudget: budget, allowedSeconds: allowed, stop: .interrupted, recorded: false))
                }
                return
            }
            self.session.addOutput(movie)
            self.session.commitConfiguration()
            let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            if let c = movie.connection(with: .video) {
                if c.isVideoOrientationSupported { c.videoOrientation = orientation }
                if movie.availableVideoCodecTypes.contains(.h264) { movie.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.h264], for: c) }
            }
            movie.maxRecordedDuration = CMTime(seconds: Double(allowed), preferredTimescale: 600)
            movie.minFreeDiskSpaceLimit = VideoPolicy.reserveBytes
            movie.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)
            self.movieOutput = movie
            movie.startRecording(to: url, recordingDelegate: self)
            let job = VideoJob(width: Int(dims.width), height: Int(dims.height), budget: budget, allowed: allowed)
            DispatchQueue.main.async {
                self.videoJob = job
                self.recordingLimit = allowed
                self.recordingSince = Date()
                self.status = "Recording. Tap the shutter to stop."
            }
        }
        return true
    }

    /// B24: stops the recording in progress, if any; the outcome arrives through `onVideo`.
    func stopVideo() {
        guard videoJob != nil else { return }
        stopRequested = true
        queue.async { [weak self] in self?.movieOutput?.stopRecording() }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        var recorded = error == nil
        var reason: VideoStop?
        if let error {
            recorded = ((error as NSError).userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) ?? false
            switch (error as? AVError)?.code {
            case .maximumDurationReached?: reason = .timeLimit
            case .diskFull?, .maximumFileSizeReached?: reason = .storage
            default: reason = .interrupted
            }
        }
        queue.async { [weak self] in
            guard let self else { return }
            if let movie = self.movieOutput {
                self.session.beginConfiguration()
                self.session.removeOutput(movie)
                self.session.sessionPreset = .photo
                self.session.commitConfiguration()
                self.movieOutput = nil
            }
            DispatchQueue.main.async {
                let job = self.videoJob
                let stop = reason ?? (self.stopRequested ? .user : .interrupted)
                self.videoJob = nil
                self.recordingSince = nil
                self.stopRequested = false
                self.ready = self.active
                if self.active { self.status = "Live preview. Nothing is saved until you capture." }
                self.onVideo?(VideoOutcome(file: outputFileURL, width: job?.width ?? 0, height: job?.height ?? 0, bitsPerSecondBudget: job?.budget ?? 0,
                                           allowedSeconds: job?.allowed ?? 0, stop: stop, recorded: recorded && job != nil))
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

/// B24: reads a finished recording back (duration and size from the file itself), writes provenance and commits it.
enum VideoSaving {
    static func save(store: ObservationStore, pending: PendingVideo, outcome: BurstCamera.VideoOutcome, lens: String) async -> String {
        guard outcome.recorded else {
            store.discardVideo(pending)
            return "The recording failed or was too short. Nothing was saved."
        }
        let duration = (try? await AVURLAsset(url: outcome.file).load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
        guard duration.isFinite, duration > 0 else {
            store.discardVideo(pending)
            return "The recording could not be read back. Nothing was saved."
        }
        let millis = Int64((duration * 1000).rounded())
        let bytes = Int64((try? outcome.file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let json = VideoSummary.provenance(instrument: pending.instrument, createdMillis: pending.createdMillis, platform: "ios", lens: lens,
                                           fileName: outcome.file.lastPathComponent, durationMillis: millis, bytes: bytes, width: outcome.width,
                                           height: outcome.height, bitsPerSecond: outcome.bitsPerSecondBudget, allowedSeconds: outcome.allowedSeconds,
                                           stop: outcome.stop)
        do {
            _ = try store.commitVideo(pending, provenanceJSON: json)
            return "Saved to Laboratory. " + VideoSummary.message(durationMillis: millis, bytes: bytes, width: outcome.width, height: outcome.height,
                                                                  stop: outcome.stop, allowedSeconds: outcome.allowedSeconds)
        } catch {
            store.discardVideo(pending)
            return "Storage failed. Nothing was saved."
        }
    }
}
#endif
