import Foundation
enum ImageOrigin:String,CaseIterable{
    case captured="Captured — provenance unverified"
    case reconstructed="Reconstructed — unavailable"
    case inferred="Inferred — unavailable"
    case externalReference="External reference — not an observation"
    case synthetic="Synthetic practice — not an observation"
    case localUnverified="Local stored original — capture provenance unverified"
}
enum ScientificOutput:CaseIterable{case resolution,opticalCalibration,length,angle,uncertainty,supportedDetail,confidenceMap}
enum ScientificIntegrity{
    static let maximumInspectionBytes=32*1024*1024
    static func origin(selected:Bool)->ImageOrigin{selected ? .localUnverified : .synthetic}
    static func outputAvailable(_ output:ScientificOutput,origin:ImageOrigin)->Bool{
        switch output{case .resolution,.opticalCalibration,.length,.angle,.uncertainty,.supportedDetail,.confidenceMap:return false}
    }
}
struct IntegritySnapshot:Equatable{
    let length:Int;let sha256:String;let createdMillis:Int64;let instrument:Instrument
}
