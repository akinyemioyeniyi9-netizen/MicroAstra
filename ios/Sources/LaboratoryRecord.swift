import Foundation
enum LaboratoryFilter:String,CaseIterable,Identifiable{
    case all="All",microscope="Microscope",telescope="Telescope"
    var id:String{rawValue}
    func accepts(_ instrument:Instrument)->Bool{
        switch self{case .all:return true;case .microscope:return instrument == .microscope;case .telescope:return instrument == .telescope}
    }
}
enum LaboratoryRecord{
    static let maxNoteUnits=500
    static func boundedNote(_ text:String,maxUnits:Int=maxNoteUnits)->String{
        // Keep whole graphemes, with the same UTF-16 unit ceiling as Android.
        var result="";var count=0
        for c in text{
            let n=String(c).utf16.count
            if n>maxUnits-count{break}
            result.append(c);count+=n
        }
        return result
    }
    static func history(_ items:[Observation],filter:LaboratoryFilter)->[Observation]{
        items.filter{filter.accepts($0.instrument)}.sorted{
            $0.createdMillis == $1.createdMillis ? $0.id.uuidString.lowercased() < $1.id.uuidString.lowercased() : $0.createdMillis > $1.createdMillis
        }
    }
    static func report(_ item:Observation,note:String)->String{
        [
            "DRAFT — NOT A VALIDATED SCIENTIFIC REPORT",
            "Observation ID: \(item.id.uuidString.lowercased())",
            "Instrument: \(item.instrument.rawValue)",
            "Stored timestamp (epoch ms): \(item.createdMillis); sensor time unverified",
            "Source: local stored original; capture provenance unverified",
            "Algorithm: no reconstruction or scientific processing performed by this draft",
            "Scientific measurements: unavailable",
            "User note (unverified):",
            boundedNote(note)
        ].joined(separator:"\n")
    }
}
