import Foundation
import CryptoKit
public enum Instrument: String, CaseIterable, Codable { case microscope = "Microscope", telescope = "Telescope" }
/// A saved observation. `url` is what the Laboratory shows (the stacked result when there is one, otherwise the
/// first original). Result sets keep every original untouched plus provenance.json; legacy single originals have
/// no provenance file.
public struct Observation: Identifiable, Equatable {
    public let id: UUID
    public let instrument: Instrument
    public let createdMillis: Int64
    public let url: URL
    public var originals: [URL]
    public var result: URL?
    public var provenance: URL?
    /// B24: the recording of a video set ("<name>.video/video.mov", or video.mp4); then `url` is the same file.
    public var video: URL?
    public init(id: UUID, instrument: Instrument, createdMillis: Int64, url: URL, originals: [URL]? = nil, result: URL? = nil, provenance: URL? = nil, video: URL? = nil) {
        self.id = id
        self.instrument = instrument
        self.createdMillis = createdMillis
        self.url = url
        self.originals = originals ?? [url]
        self.result = result
        self.provenance = provenance
        self.video = video
    }
}

/// B24: a recording in progress, written into "<name>.video.pending/video.mov" (QuickTime, as AVCaptureMovieFileOutput writes) until `ObservationStore.commitVideo`.
public struct PendingVideo {
    public let directory: URL
    public let instrument: Instrument
    public let createdMillis: Int64
    public let id: UUID
    public var file: URL { directory.appendingPathComponent("video.mov") }
}
public enum ObservationError: Error { case invalidJPEG, invalidDate, missing, invalidResult }
// Identity (instrument, time, id) is encoded in the name: a single original "<name>.jpg" or a result-set directory
// "<name>.result/" holding frame_N.jpg, optional result.png and provenance.json. One deletion removes everything.
public final class ObservationStore {
    /// Largest capture set kept as one result (Stars and later modes take more frames than the burst stack).
    public static let maxOriginals = 32
    private let root: URL
    public init(root: URL) {
        self.root = root
        // Recover only our uncommitted result sets; never delete committed observations.
        let pending = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for url in pending where url.lastPathComponent.hasSuffix(".result.pending") || url.lastPathComponent.hasSuffix(".video.pending") { try? FileManager.default.removeItem(at: url) }
    }
    private static func isJPEG(_ d: Data) -> Bool { d.count >= 4 && d.prefix(2) == Data([255, 216]) && d.suffix(2) == Data([255, 217]) }
    private static func isPNG(_ d: Data) -> Bool { d.prefix(8) == Data([137, 80, 78, 71, 13, 10, 26, 10]) }
    private func prepareRoot() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        #if os(iOS)
        var localRoot = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try localRoot.setResourceValues(values)
        #endif
    }
    private func write(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    /// Saves one capture as a result set: every original byte-for-byte, the stacked `resultPNG` when the engine
    /// produced one, and `provenanceJSON`. Written to a pending directory and committed by one move.
    public func saveResult(instrument: Instrument, originals: [Data], resultPNG: Data?, provenanceJSON: String, now: Int64) throws -> Observation {
        guard now >= 0 else { throw ObservationError.invalidDate }
        guard (1...Self.maxOriginals).contains(originals.count), originals.allSatisfy(Self.isJPEG) else { throw ObservationError.invalidJPEG }
        guard resultPNG.map(Self.isPNG) ?? true, provenanceJSON.hasPrefix("{"), provenanceJSON.hasSuffix("}") else { throw ObservationError.invalidResult }
        try prepareRoot()
        let id = UUID()
        let name = "\(instrument.rawValue)_\(now)_\(id.uuidString).result"
        let temp = root.appendingPathComponent(name + ".pending", isDirectory: true)
        let target = root.appendingPathComponent(name, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        for (i, data) in originals.enumerated() { try write(data, to: temp.appendingPathComponent(Provenance.originalName(i))) }
        if let png = resultPNG { try write(png, to: temp.appendingPathComponent("result.png")) }
        try write(Data(provenanceJSON.utf8), to: temp.appendingPathComponent("provenance.json"))
        try FileManager.default.moveItem(at: temp, to: target)
        guard let saved = resultSet(target, id: id, instrument: instrument, created: now) else { throw ObservationError.missing }
        return saved
    }

    /// B24: free bytes for important data on the volume that holds observations; nil when not reported.
    public func freeBytes() -> Int64? {
        let probe = FileManager.default.fileExists(atPath: root.path) ? root : root.deletingLastPathComponent()
        #if os(iOS)
        return (try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        #else
        return (try? probe.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity.map(Int64.init)
        #endif
    }

    /// B24: starts a video set; the recorder writes `PendingVideo.file`. Uncommitted sets are removed on next start.
    public func beginVideo(instrument: Instrument, now: Int64) throws -> PendingVideo {
        guard now >= 0 else { throw ObservationError.invalidDate }
        try prepareRoot()
        let id = UUID()
        let dir = root.appendingPathComponent("\(instrument.rawValue)_\(now)_\(id.uuidString).video.pending", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        return PendingVideo(directory: dir, instrument: instrument, createdMillis: now, id: id)
    }

    /// B24: commits a finished recording (must be an MP4/QuickTime file: "ftyp" box first) with its provenance by one move.
    public func commitVideo(_ pending: PendingVideo, provenanceJSON: String) throws -> Observation {
        guard provenanceJSON.hasPrefix("{"), provenanceJSON.hasSuffix("}") else { throw ObservationError.invalidResult }
        let handle = try FileHandle(forReadingFrom: pending.file)
        let header = try handle.read(upToCount: 8) ?? Data()
        try? handle.close()
        guard header.count == 8, header.subdata(in: 4..<8) == Data("ftyp".utf8) else { throw ObservationError.invalidResult }
        try write(Data(provenanceJSON.utf8), to: pending.directory.appendingPathComponent("provenance.json"))
        let target = root.appendingPathComponent(String(pending.directory.lastPathComponent.dropLast(".pending".count)), isDirectory: true)
        try FileManager.default.moveItem(at: pending.directory, to: target)
        guard let saved = videoSet(target, id: pending.id, instrument: pending.instrument, created: pending.createdMillis) else { throw ObservationError.missing }
        return saved
    }

    public func discardVideo(_ pending: PendingVideo) { try? FileManager.default.removeItem(at: pending.directory) }

    private func videoSet(_ dir: URL, id: UUID, instrument: Instrument, created: Int64) -> Observation? {
        guard let video = ["video.mov", "video.mp4"].map({ dir.appendingPathComponent($0) })
            .first(where: { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }) else { return nil }
        let resolved = video.standardizedFileURL.resolvingSymlinksInPath()
        let provenanceURL = dir.appendingPathComponent("provenance.json")
        let provenance = FileManager.default.fileExists(atPath: provenanceURL.path) ? provenanceURL.standardizedFileURL.resolvingSymlinksInPath() : nil
        return Observation(id: id, instrument: instrument, createdMillis: created, url: resolved, originals: [resolved], provenance: provenance, video: resolved)
    }

    private func resultSet(_ dir: URL, id: UUID, instrument: Instrument, created: Int64) -> Observation? {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey]) else { return nil }
        let frames = files.compactMap { url -> (Int, URL)? in
            let name = url.lastPathComponent
            let digits = name.dropFirst(6).dropLast(4)
            guard name.hasPrefix("frame_"), name.hasSuffix(".jpg"), (1...2).contains(digits.count), digits.allSatisfy(\.isASCII),
                  digits.allSatisfy(\.isNumber), digits.count == 1 || digits.first != "0", let n = Int(digits),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
            return (n, url.standardizedFileURL.resolvingSymlinksInPath())
        }.sorted { $0.0 < $1.0 }.map { $0.1 }
        guard let first = frames.first else { return nil }
        let resultURL = dir.appendingPathComponent("result.png")
        let provenanceURL = dir.appendingPathComponent("provenance.json")
        let result = FileManager.default.fileExists(atPath: resultURL.path) ? resultURL.standardizedFileURL.resolvingSymlinksInPath() : nil
        let provenance = FileManager.default.fileExists(atPath: provenanceURL.path) ? provenanceURL.standardizedFileURL.resolvingSymlinksInPath() : nil
        return Observation(id: id, instrument: instrument, createdMillis: created, url: result ?? first, originals: frames, result: result, provenance: provenance)
    }
    public func save(instrument: Instrument, bytes: Data, now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) throws -> Observation {
        guard now >= 0 else { throw ObservationError.invalidDate }
        guard Self.isJPEG(bytes) else { throw ObservationError.invalidJPEG }
        try prepareRoot()
        let id = UUID()
        let url = root.appendingPathComponent("\(instrument.rawValue)_\(now)_\(id.uuidString).jpg")
        try write(bytes, to: url)
        return Observation(id: id, instrument: instrument, createdMillis: now, url: url.standardizedFileURL.resolvingSymlinksInPath())
    }
    public func list() throws -> [Observation] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isRegularFileKey,.isDirectoryKey,.isSymbolicLinkKey]).compactMap { url in
            let v = try url.resourceValues(forKeys: [.isRegularFileKey,.isDirectoryKey,.isSymbolicLinkKey])
            guard v.isSymbolicLink != true, ["jpg", "result", "video"].contains(url.pathExtension) else { return nil }
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "_")
            guard parts.count == 3, let instrument = Instrument(rawValue: String(parts[0])), let time = Int64(parts[1]), time >= 0, let id = UUID(uuidString: String(parts[2])) else { return nil }
            if url.pathExtension == "result" {
                return v.isDirectory == true ? resultSet(url, id: id, instrument: instrument, created: time) : nil
            }
            if url.pathExtension == "video" {
                return v.isDirectory == true ? videoSet(url, id: id, instrument: instrument, created: time) : nil
            }
            guard v.isRegularFile == true else { return nil }
            return Observation(id: id,instrument: instrument,createdMillis: time,url: url.standardizedFileURL.resolvingSymlinksInPath())
        }.sorted { $0.createdMillis > $1.createdMillis }
    }
    // Current-byte fingerprint only, no capture-time baseline or authenticity.
    func inspectIntegrity(id:UUID,instrument:Instrument)throws->IntegritySnapshot{
        let matches=try list().filter{$0.id==id && $0.instrument==instrument}
        guard matches.count==1,let item=matches.first else{throw ObservationError.missing}
        let before=try item.url.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey])
        guard let size=before.fileSize,size>0,size<=ScientificIntegrity.maximumInspectionBytes else{throw NativeBufferError.overBudget}
        let handle=try FileHandle(forReadingFrom:item.url)
        defer{try? handle.close()}
        var digest=SHA256();var count=0
        while let chunk=try handle.read(upToCount:65536),!chunk.isEmpty{
            count+=chunk.count
            guard count<=ScientificIntegrity.maximumInspectionBytes else{throw NativeBufferError.overBudget}
            digest.update(data:chunk)
        }
        let after=try item.url.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey])
        guard count==size,after.fileSize==size,after.contentModificationDate==before.contentModificationDate else{throw ObservationError.missing}
        return IntegritySnapshot(length:count,sha256:digest.finalize().map{String(format:"%02x",$0)}.joined(),createdMillis:item.createdMillis,instrument:item.instrument)
    }
    public func delete(id: UUID) throws {
        guard let item = try list().first(where: { $0.id == id }) else { throw ObservationError.missing }
        let parent = item.url.deletingLastPathComponent()
        try FileManager.default.removeItem(at: ["result", "video"].contains(parent.pathExtension) ? parent : item.url)
    }
}
