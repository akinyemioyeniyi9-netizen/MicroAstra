import Foundation
enum MicroscopyOperation:String,CaseIterable,Identifiable {
    case focusStack="Focus stacking",macroReconstruction="Macro reconstruction",opticalCorrection="Optical correction",extendedDepth="Extended depth of field",scaleBar="Scale bar",measurement="Measurement",structureAnalysis="Structure analysis",cellCount="Cell counting",microstructure3D="3D microstructure"
    var id:String{rawValue}
}
enum EvidenceState {case notAvailable,presentUnverified}
struct MicroscopyEvidence {
    var original:EvidenceState = .notAvailable
    var geometry:EvidenceState = .notAvailable
    var focus:EvidenceState = .notAvailable
    var scaleReference:EvidenceState = .notAvailable
    var uncertainty:EvidenceState = .notAvailable
    var resolvedStructures:EvidenceState = .notAvailable
    var multipleViews:EvidenceState = .notAvailable
}
enum MicroscopyReadiness {
    static func missing(_ op:MicroscopyOperation,_ e:MicroscopyEvidence)->[String]{
        var fields:[(String,EvidenceState)]=[("Original capture provenance",e.original),("Capture geometry",e.geometry),("Focus evidence",e.focus)]
        if [.scaleBar,.measurement,.structureAnalysis,.cellCount,.microstructure3D].contains(op){fields += [("Known-scale reference",e.scaleReference),("Uncertainty evidence",e.uncertainty)]}
        if [.structureAnalysis,.cellCount,.microstructure3D].contains(op){fields.append(("Resolved structure evidence",e.resolvedStructures))}
        if [.focusStack,.extendedDepth,.microstructure3D].contains(op){fields.append(("Multiple views or focus-plane evidence",e.multipleViews))}
        return fields.filter{$0.1 == .notAvailable}.map{$0.0}
    }
    static func available(_ op:MicroscopyOperation)->Bool {
        switch op {case .focusStack,.macroReconstruction,.opticalCorrection,.extendedDepth,.scaleBar,.measurement,.structureAnalysis,.cellCount,.microstructure3D:return false}
    }
}
enum MicroscopyNote {
    static let maxLength=500
    static func bounded(_ text:String)->String{
        // Preserve complete grapheme clusters within the same UTF-16 budget.
        var result="",used=0
        for c in text {let n=String(c).utf16.count;if used+n>maxLength{break};result.append(c);used+=n}
        return result
    }
}
