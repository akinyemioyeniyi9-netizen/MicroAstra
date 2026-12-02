import Foundation

// Pure guard logic is tested on the macOS host; it does not assert hardware support.
enum LabPolicy {
    static func mayStart(acknowledged: Bool, foreground: Bool, permitted: Bool, physicalRearLens: Bool) -> Bool {
        acknowledged && foreground && permitted && physicalRearLens
    }
    static func bounded(_ value: Double, _ low: Double, _ high: Double) -> Bool {
        value.isFinite && low.isFinite && high.isFinite && low <= high && value >= low && value <= high
    }
    static let maxBytes = 32 * 1024 * 1024
    static let maxRecords = 20
}

// Shared cancellation token: invalidate queued work as soon as main revokes consent.
final class LabRunGate {
    private let lock = NSLock()
    private var token: Int?
    func activate(_ value: Int) { lock.lock(); defer { lock.unlock() }; token = value }
    func revoke() { lock.lock(); defer { lock.unlock() }; token = nil }
    func allows(_ value: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return token == value }
}

#if os(iOS)
import SwiftUI
import UIKit
import AVFoundation
import ImageIO
import CryptoKit

private struct CaptureEvidence: Codable {
    let schemaVersion: Int
    let captureID: UUID
    let capturedAt: Date
    let lensType: String
    let reportedLensPosition: Double
    let reportedISO: Double
    let reportedExposureSeconds: Double
    let focusMode: String
    let exposureMode: String
    let requestedFocus: Double?
    let requestedISO: Double?
    let requestedExposureSeconds: Double?
    let exifISO: Double?
    let exifExposureSeconds: Double?
    let pixelWidth: Int
    let pixelHeight: Int
    let bytes: Int
    let sha256: String
    let claim: String
}
private struct DeviceSnapshot {
    let lens: String
    let focus, iso, seconds: Double
    let focusMode, exposureMode: String
    let requestedFocus, requestedISO, requestedSeconds: Double?
}
private struct PendingPhoto {
    let id: Int64
    let generation: Int
    let operation: UUID
    let snapshot: DeviceSnapshot
    var data: Data? = nil
    var failed = false
}
private enum LabError: Error { case unsupported, invalid, capacity, missing }
private struct LabStore {
    let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ControlledCameraLab", isDirectory: true)
    func records() throws -> [URL] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return [] }
        return try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]).filter {
            let v = try $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return v.isDirectory == true && v.isSymbolicLink != true && UUID(uuidString: $0.lastPathComponent) != nil
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    func save(_ data: Data, snapshot s: DeviceSnapshot) throws -> (CaptureEvidence, UIImage?) {
        guard data.count >= 4, data.count <= LabPolicy.maxBytes, data.prefix(2) == Data([255,216]),
              data.suffix(2) == Data([255,217]),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = (properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue,
              width > 0, height > 0, s.focus.isFinite, s.iso.isFinite, s.seconds.isFinite else { throw LabError.invalid }
        guard try records().count < LabPolicy.maxRecords else { throw LabError.capacity }
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any]
        let exifISO = (exif?[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first?.doubleValue
        let exifSeconds = (exif?[kCGImagePropertyExifExposureTime as String] as? NSNumber)?.doubleValue
        let id = UUID()
        let evidence = CaptureEvidence(schemaVersion: 1, captureID: id, capturedAt: Date(),
            lensType: s.lens, reportedLensPosition: s.focus, reportedISO: s.iso,
            reportedExposureSeconds: s.seconds, focusMode: s.focusMode, exposureMode: s.exposureMode,
            requestedFocus: s.requestedFocus, requestedISO: s.requestedISO, requestedExposureSeconds: s.requestedSeconds,
            exifISO: exifISO, exifExposureSeconds: exifSeconds, pixelWidth: width, pixelHeight: height,
            bytes: data.count, sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
            claim: "Standard camera JPEG; device/EXIF metadata reported, not independently calibrated.")
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var excluded = root
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
        let staging = root.appendingPathComponent(".pending-" + id.uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        try data.write(to: staging.appendingPathComponent("original.jpg"), options: [.atomic, .completeFileProtection])
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(evidence).write(to: staging.appendingPathComponent("evidence.json"), options: [.atomic, .completeFileProtection])
        try fm.moveItem(at: staging, to: root.appendingPathComponent(id.uuidString, isDirectory: true))
        let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 800] as CFDictionary)
        return (evidence, cg.map { UIImage(cgImage: $0) })
    }
    func latest() throws -> (CaptureEvidence, UIImage?)? {
        let dirs = try records()
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let candidates = try dirs.map { dir -> (CaptureEvidence, URL) in
            let metadata = dir.appendingPathComponent("evidence.json")
            let v = try metadata.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard v.isRegularFile == true, v.isSymbolicLink != true,
                  let size = v.fileSize, size > 0, size <= 65536 else { throw LabError.invalid }
            let e = try decoder.decode(CaptureEvidence.self, from: Data(contentsOf: metadata))
            guard e.schemaVersion == 1, e.captureID.uuidString == dir.lastPathComponent else { throw LabError.invalid }
            return (e, dir)
        }
        guard let (e, dir) = candidates.max(by: { $0.0.capturedAt < $1.0.capturedAt }) else { return nil }
        let url = dir.appendingPathComponent("original.jpg")
        let v = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard v.isRegularFile == true, v.isSymbolicLink != true, let size = v.fileSize,
              size == e.bytes, size > 0, size <= LabPolicy.maxBytes else { throw LabError.invalid }
        let bytes = try Data(contentsOf: url)
        guard bytes.count == size,
              SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == e.sha256,
              let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { throw LabError.invalid }
        let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 800] as CFDictionary)
        return (e, cg.map { UIImage(cgImage: $0) })
    }
    func clear() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }
}

private final class CameraLab: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "MicroAstra.controlledCamera")
    private let output = AVCapturePhotoOutput()
    private let store = LabStore()
    private let runGate = LabRunGate()
    // Session state below is confined to queue; published state and generation to main.
    private var device: AVCaptureDevice?
    private var pending: PendingPhoto?
    private var requestedFocus: Double?
    private var requestedISO: Double?
    private var requestedSeconds: Double?
    private var generation = 0
    private var operation: UUID?
    private var observers: [NSObjectProtocol] = []
    @Published private(set) var lenses: [AVCaptureDevice] = []
    @Published private(set) var active = false
    @Published private(set) var starting = false
    @Published private(set) var busy = false
    @Published private(set) var status = "Camera stopped. Explicit consent required."
    @Published private(set) var focusSupported = false
    @Published private(set) var exposureSupported = false
    @Published private(set) var range = ""
    @Published private(set) var count = 0
    @Published private(set) var evidence: CaptureEvidence?
    @Published private(set) var thumbnail: UIImage?
    override init() {
        super.init()
        for name in [AVCaptureSession.wasInterruptedNotification, AVCaptureSession.runtimeErrorNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: session, queue: .main) { [weak self] _ in
                self?.stop("Session interrupted or failed. Explicitly restart.")
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            if ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical { self?.stop("Stopped due to device temperature.") }
        })
        refresh()
    }
    deinit { for observer in observers { NotificationCenter.default.removeObserver(observer) } }
    static func label(_ d: AVCaptureDevice) -> String {
        switch d.deviceType {
        case .builtInWideAngleCamera: return "Wide"
        case .builtInUltraWideCamera: return "Ultra wide"
        case .builtInTelephotoCamera: return "Telephoto"
        default: return "Rear physical camera"
        }
    }
    func refresh() {
        guard !active && !starting else { return }
        lenses = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera], mediaType: .video, position: .back).devices.filter { !$0.isVirtualDevice && $0.position == .back }
        do {
            count = try store.records().count
            if let (e, image) = try store.latest() {
                evidence = e; thumbnail = image
                status = "Latest stored JPEG hash matches its local evidence record."
            } else { evidence = nil; thumbnail = nil }
        } catch { evidence = nil; thumbnail = nil; status = "Local record inventory or integrity check failed." }
    }
    func start(id: String, acknowledged: Bool) {
        guard acknowledged, UIApplication.shared.applicationState == .active, !active, !starting,
              let selected = lenses.first(where: { $0.uniqueID == id }), !selected.isVirtualDevice,
              ProcessInfo.processInfo.thermalState != .serious, ProcessInfo.processInfo.thermalState != .critical else { status = "Start blocked by consent, device or session state."; return }
        generation += 1; let token = generation
        starting = true; status = "Checking camera permission."
        let proceed: (Bool) -> Void = { [weak self] granted in
            DispatchQueue.main.async {
                guard let self = self, self.generation == token else { return }
                guard LabPolicy.mayStart(acknowledged: acknowledged, foreground: UIApplication.shared.applicationState == .active, permitted: granted, physicalRearLens: !selected.isVirtualDevice) else {
                    self.stop("Permission denied or app inactive. Check Settings and explicitly restart."); return
                }
                self.runGate.activate(token)
                self.configure(selected, token: token)
            }
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: proceed(true)
        case .notDetermined: AVCaptureDevice.requestAccess(for: .video, completionHandler: proceed)
        default: proceed(false)
        }
    }
    private func configure(_ selected: AVCaptureDevice, token: Int) {
        queue.async {
            guard self.runGate.allows(token) else { return }
            self.pending = nil
            self.session.beginConfiguration()
            for input in self.session.inputs { self.session.removeInput(input) }
            for out in self.session.outputs { self.session.removeOutput(out) }
            do {
                guard self.session.canSetSessionPreset(.photo) else { throw LabError.unsupported }
                self.session.sessionPreset = .photo
                let input = try AVCaptureDeviceInput(device: selected)
                guard self.session.canAddInput(input) else { throw LabError.unsupported }
                self.session.addInput(input)
                guard self.session.canAddOutput(self.output) else { throw LabError.unsupported }
                self.session.addOutput(self.output)
                self.output.maxPhotoQualityPrioritization = .speed
                try selected.lockForConfiguration()
                if selected.isFocusModeSupported(.continuousAutoFocus) { selected.focusMode = .continuousAutoFocus }
                if selected.isExposureModeSupported(.continuousAutoExposure) { selected.exposureMode = .continuousAutoExposure }
                if selected.hasTorch && selected.isTorchModeSupported(.off) { selected.torchMode = .off }
                selected.unlockForConfiguration()
                self.session.commitConfiguration()
            } catch {
                self.session.commitConfiguration()
                DispatchQueue.main.async { if self.generation == token { self.stop("Camera configuration failed.") } }
                return
            }
            self.device = selected; self.requestedFocus = nil; self.requestedISO = nil; self.requestedSeconds = nil
            guard self.runGate.allows(token) else { return }
            self.session.startRunning()
            if !self.runGate.allows(token) { self.session.stopRunning(); return }
            let running = self.session.isRunning
            let jpeg = self.output.availablePhotoCodecTypes.contains(.jpeg)
            let focus = selected.isFocusModeSupported(.locked) && selected.isLockingFocusWithCustomLensPositionSupported
            let exposure = selected.isExposureModeSupported(.custom)
            let format = selected.activeFormat
            let range = String(format: "ISO %.0f–%.0f; exposure %.6f–%.6f s", format.minISO, format.maxISO, CMTimeGetSeconds(format.minExposureDuration), CMTimeGetSeconds(format.maxExposureDuration))
            DispatchQueue.main.async {
                guard self.generation == token else { return }
                guard running && jpeg && UIApplication.shared.applicationState == .active else { self.stop("JPEG session unavailable."); return }
                self.starting = false; self.active = true; self.focusSupported = focus; self.exposureSupported = exposure
                self.range = range; self.status = "Live standard camera: " + Self.label(selected) + ". No optical or scientific claims."
                DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
                    if let self = self, self.generation == token { self.stop("Two-minute trial ended. Restart explicitly.") }
                }
            }
        }
    }
    func stop(_ message: String = "Camera stopped.") {
        runGate.revoke()
        generation += 1; operation = nil; active = false; starting = false; busy = false
        focusSupported = false; exposureSupported = false; range = ""; status = message
        queue.async {
            self.pending = nil
            if self.session.isRunning { self.session.stopRunning() }
            self.session.beginConfiguration()
            for input in self.session.inputs { self.session.removeInput(input) }
            for out in self.session.outputs { self.session.removeOutput(out) }
            self.session.commitConfiguration(); self.device = nil
        }
    }
    private func beginOperation() -> (Int, UUID)? {
        guard active && !busy && UIApplication.shared.applicationState == .active else { return nil }
        let op = UUID(); operation = op; busy = true
        let token = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            if let self = self, self.generation == token && self.operation == op { self.stop("Operation timed out. Restart explicitly.") }
        }
        return (token, op)
    }
    private func finish(_ token: Int, _ op: UUID, _ message: String) {
        DispatchQueue.main.async {
            guard self.generation == token && self.operation == op else { return }
            self.operation = nil; self.busy = false; self.status = message
        }
    }
    func focus(_ value: Double) {
        guard LabPolicy.bounded(value, 0, 1), focusSupported, let (token, op) = beginOperation() else { status = "Focus requires a supported lens and a value from 0 to 1."; return }
        queue.async {
            guard self.runGate.allows(token), let d = self.device, d.isFocusModeSupported(.locked), d.isLockingFocusWithCustomLensPositionSupported else { self.finish(token, op, "Manual focus unavailable."); return }
            do {
                try d.lockForConfiguration()
                self.requestedFocus = value
                d.setFocusModeLocked(lensPosition: Float(value)) { _ in
                    self.queue.async { self.finish(token, op, String(format: "Reported focus %.3f; verify visual response.", d.lensPosition)) }
                }
                d.unlockForConfiguration()
            } catch { self.finish(token, op, "Focus configuration failed.") }
        }
    }
    func exposure(iso: Double, seconds: Double) {
        guard exposureSupported, iso.isFinite, seconds.isFinite, let (token, op) = beginOperation() else { status = "Manual exposure requires supported numeric values."; return }
        queue.async {
            guard self.runGate.allows(token), let d = self.device, d.isExposureModeSupported(.custom),
                  LabPolicy.bounded(iso, Double(d.activeFormat.minISO), Double(d.activeFormat.maxISO)),
                  LabPolicy.bounded(seconds, CMTimeGetSeconds(d.activeFormat.minExposureDuration), CMTimeGetSeconds(d.activeFormat.maxExposureDuration)) else {
                self.finish(token, op, "Values outside the current lens range."); return
            }
            let duration = CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
            guard duration.isValid, CMTimeCompare(duration, d.activeFormat.minExposureDuration) >= 0,
                  CMTimeCompare(duration, d.activeFormat.maxExposureDuration) <= 0 else { self.finish(token, op, "Duration not representable within lens range."); return }
            do {
                try d.lockForConfiguration()
                self.requestedISO = iso; self.requestedSeconds = seconds
                d.setExposureModeCustom(duration: duration, iso: Float(iso)) { _ in
                    self.queue.async { self.finish(token, op, String(format: "Reported ISO %.0f, %.6f s; verify capture metadata.", d.iso, CMTimeGetSeconds(d.exposureDuration))) }
                }
                d.unlockForConfiguration()
            } catch { self.finish(token, op, "Exposure configuration failed.") }
        }
    }
    func capture() {
        guard count < LabPolicy.maxRecords, let (token, op) = beginOperation() else { status = "Capture unavailable or local record limit reached."; return }
        queue.async {
            guard self.runGate.allows(token), let d = self.device, self.session.isRunning, self.output.availablePhotoCodecTypes.contains(.jpeg), self.output.supportedFlashModes.contains(.off) else { self.finish(token, op, "JPEG capture unavailable."); return }
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            settings.photoQualityPrioritization = .speed
            settings.flashMode = .off
            self.pending = PendingPhoto(id: settings.uniqueID, generation: token, operation: op,
                snapshot: DeviceSnapshot(lens: Self.label(d), focus: Double(d.lensPosition), iso: Double(d.iso),
                    seconds: CMTimeGetSeconds(d.exposureDuration), focusMode: String(describing: d.focusMode), exposureMode: String(describing: d.exposureMode),
                    requestedFocus: self.requestedFocus, requestedISO: self.requestedISO, requestedSeconds: self.requestedSeconds))
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let id = photo.resolvedSettings.uniqueID
        let bytes = error == nil ? photo.fileDataRepresentation() : nil
        queue.async {
            guard self.pending?.id == id else { return }
            self.pending?.data = bytes
            self.pending?.failed = bytes == nil
        }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        let id = resolvedSettings.uniqueID
        queue.async {
            guard let p = self.pending, p.id == id else { return }
            self.pending = nil
            guard error == nil, !p.failed, let data = p.data else { self.finish(p.generation, p.operation, "Capture failed."); return }
            DispatchQueue.main.async {
                guard self.generation == p.generation, self.operation == p.operation, self.active, UIApplication.shared.applicationState == .active else { return }
                defer { self.operation = nil; self.busy = false }
                do {
                    let (e, image) = try self.store.save(data, snapshot: p.snapshot)
                    self.evidence = e; self.thumbnail = image
                    self.count = try self.store.records().count
                    self.status = "Local original and metadata saved; no scientific validation."
                } catch { self.status = "Local storage failed or limit reached. Inspect record count." }
            }
        }
    }
    func clearRecords() {
        guard !active && !starting && !busy else { return }
        do { try store.clear(); evidence = nil; thumbnail = nil; count = 0; status = "Local test records deleted." }
        catch { status = "Deletion failed." }
    }
}

private struct LivePreview: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> Preview {
        let view = Preview(); view.layerView.session = session; view.layerView.videoGravity = .resizeAspect; return view
    }
    func updateUIView(_ view: Preview, context: Context) {}
    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var layerView: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

private struct CameraLabView: View {
    @StateObject private var lab = CameraLab()
    @Environment(\.scenePhase) private var scene
    @State private var agreed = false
    @State private var lens = ""
    @State private var focus = ""
    @State private var iso = ""
    @State private var exposure = ""
    @State private var deleting = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("CONTROLLED PERSONAL VALIDATION").font(.headline)
                    Text("Indoor stationary targets only: printed text, plain fabric or a matte object under diffuse room light. Never aim at the Sun, lasers or intense lights. No astronomy, medical use, scientific processing, export or upload.")
                    Toggle("I understand and agree to the indoor test limits", isOn: $agreed).onChange(of: agreed) { if !$0 { lab.stop() } }
                    Picker("Physical rear lens", selection: $lens) {
                        Text("Select lens").tag("")
                        ForEach(lab.lenses, id: \.uniqueID) { d in Text(CameraLab.label(d)).tag(d.uniqueID) }
                    }.disabled(lab.active || lab.starting)
                    Button("Refresh rear lenses") { lab.refresh(); lens = "" }.disabled(lab.active || lab.starting).frame(minHeight: 44)
                    Button("Start selected camera") { lab.start(id: lens, acknowledged: agreed) }.disabled(!agreed || lens.isEmpty || lab.active || lab.starting || scene != .active).frame(minHeight: 44)
                    Button("Stop camera") { lab.stop(); agreed = false }.disabled(!lab.active && !lab.starting).frame(minHeight: 44)
                    if lab.active {
                        LivePreview(session: lab.session).frame(height: 280).accessibilityLabel("Live standard camera feed")
                        Text("To switch actual lenses: stop, select another lens, confirm limits, restart.")
                        Text(lab.range).font(.caption)
                        if lab.focusSupported {
                            TextField("Focus position 0–1 (not distance)", text: $focus).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            Button("Apply focus") { if let n = Double(focus) { lab.focus(n) } }.disabled(lab.busy || Double(focus) == nil).frame(minHeight: 44)
                        }
                        if lab.exposureSupported {
                            TextField("ISO", text: $iso).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            TextField("Exposure in seconds", text: $exposure).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            Button("Apply exposure and ISO") { if let i = Double(iso), let s = Double(exposure) { lab.exposure(iso: i, seconds: s) } }.disabled(lab.busy || Double(iso) == nil || Double(exposure) == nil).frame(minHeight: 44)
                        }
                        Button("Capture standard JPEG") { lab.capture() }.buttonStyle(.borderedProminent).disabled(lab.busy || lab.count >= LabPolicy.maxRecords).frame(minHeight: 44)
                    }
                    Text(lab.status).accessibilityLabel("Camera status: " + lab.status)
                    Text("Local test records: \(lab.count)/\(LabPolicy.maxRecords)")
                    if let image = lab.thumbnail { Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 220).accessibilityLabel("Latest standard JPEG preview") }
                    if let e = lab.evidence {
                        Text("Latest capture: \(e.pixelWidth) × \(e.pixelHeight), \(e.lensType)")
                        Text(String(format: "Reported ISO %.0f, exposure %.6f s, focus %.3f", e.reportedISO, e.reportedExposureSeconds, e.reportedLensPosition))
                        Text("EXIF ISO: " + (e.exifISO.map { String(format: "%.0f", $0) } ?? "unavailable"))
                        Text("EXIF exposure: " + (e.exifExposureSeconds.map { String(format: "%.6f s", $0) } ?? "unavailable"))
                        Text("SHA-256: " + e.sha256).font(.caption).textSelection(.enabled)
                    }
                    Button("Delete all local test records", role: .destructive) { deleting = true }.disabled(lab.active || lab.starting || lab.busy).frame(minHeight: 44)
                }.padding()
            }.navigationTitle("MA Camera Lab")
        }.onChange(of: scene) { phase in
            if phase == .background || (phase == .inactive && (lab.active || lab.starting)) { agreed = false; lab.stop("App left foreground. Restart explicitly.") }
        }.onDisappear { agreed = false; lab.stop() }
        .confirmationDialog("Delete all local test records?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete originals and metadata", role: .destructive) { lab.clearRecords() }
            Button("Cancel", role: .cancel) {}
        }
    }
}

@main struct MicroAstraCameraLabApp: App {
    var body: some Scene { WindowGroup { CameraLabView() } }
}
#endif
