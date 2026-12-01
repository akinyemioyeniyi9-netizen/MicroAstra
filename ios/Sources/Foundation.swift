import MicroAstraCore
public enum EngineBridge {
    public static var abiVersion: UInt32 { ma_abi_version() }
    public static var capabilityFlags: UInt64 {
        var flags: UInt64 = 0
        return ma_query_capabilities(ma_abi_version(), &flags) == 0 ? flags : 0
    }
}
#if canImport(AVFoundation) && canImport(SwiftUI) && os(iOS)
import AVFoundation
import SwiftUI
public struct CameraInventory {
    public let count: Int
    public static func read() -> CameraInventory {
        let session = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera], mediaType: .video, position: .unspecified)
        return CameraInventory(count: session.devices.count)
    }
}
public struct FoundationView: View {
    @Environment(\.colorScheme) private var scheme
    public init() {}
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("MicroAstra").font(.largeTitle.weight(.semibold))
                Text("Research foundation • capture not yet available")
                Text("Engine interface v\(EngineBridge.abiVersion)")
                Text(EngineBridge.capabilityFlags == 7 ? "CPU reference available; GPU and AI not enabled" : "Engine capabilities unavailable")
                Text("Camera identifiers: \(CameraInventory.read().count); RAW capability not assessed")
                Button("Microscope — unavailable") {}.disabled(true).frame(minHeight: 44)
                Button("Telescope — unavailable") {}.disabled(true).frame(minHeight: 44)
                Text("No camera capture or scientific measurement is enabled.")
            }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
        }.background(scheme == .dark ? Color(red: 11/255, green: 12/255, blue: 15/255) : Color(red: 244/255, green: 244/255, blue: 242/255))
         .tint(scheme == .dark ? Color(red: 130/255, green: 168/255, blue: 1) : Color(red: 10/255, green: 92/255, blue: 1))
    }
}
#endif
