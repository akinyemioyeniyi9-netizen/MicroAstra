import Foundation
public enum Instrument: String, CaseIterable, Codable { case microscope = "Microscope", telescope = "Telescope" }
public struct Observation: Identifiable, Equatable {
    public let id: UUID
    public let instrument: Instrument
    public let createdMillis: Int64
    public let url: URL
}
public enum ObservationError: Error { case invalidJPEG, invalidDate, missing }
public final class ObservationStore {
    private let root: URL
    public init(root: URL) { self.root = root }
    public func save(instrument: Instrument, bytes: Data, now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) throws -> Observation {
        guard now >= 0 else { throw ObservationError.invalidDate }
        guard bytes.count >= 4, bytes.prefix(2) == Data([255,216]), bytes.suffix(2) == Data([255,217]) else { throw ObservationError.invalidJPEG }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        #if os(iOS)
        var localRoot = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try localRoot.setResourceValues(values)
        #endif
        let id = UUID()
        let url = root.appendingPathComponent("\(instrument.rawValue)_\(now)_\(id.uuidString).jpg")
        #if os(iOS)
        try bytes.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try bytes.write(to: url, options: .atomic)
        #endif
        return Observation(id: id, instrument: instrument, createdMillis: now, url: url.standardizedFileURL.resolvingSymlinksInPath())
    }
    public func list() throws -> [Observation] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isRegularFileKey,.isSymbolicLinkKey]).compactMap { url in
            let v = try url.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey])
            guard v.isRegularFile == true, v.isSymbolicLink != true, url.pathExtension == "jpg" else { return nil }
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "_")
            guard parts.count == 3, let instrument = Instrument(rawValue: String(parts[0])), let time = Int64(parts[1]), time >= 0, let id = UUID(uuidString: String(parts[2])) else { return nil }
            return Observation(id: id,instrument: instrument,createdMillis: time,url: url.standardizedFileURL.resolvingSymlinksInPath())
        }.sorted { $0.createdMillis > $1.createdMillis }
    }
    public func delete(id: UUID) throws {
        guard let item = try list().first(where: { $0.id == id }) else { throw ObservationError.missing }
        try FileManager.default.removeItem(at: item.url)
    }
}
public enum CaptureGate {
    public static func canOpen(validationEnabled: Bool, acknowledged: Bool, permissionGranted: Bool, available: Bool) -> Bool {
        validationEnabled && acknowledged && permissionGranted && available
    }
}
