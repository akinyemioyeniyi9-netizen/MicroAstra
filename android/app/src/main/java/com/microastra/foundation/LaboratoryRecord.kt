package com.microastra.foundation

enum class LaboratoryFilter { ALL, MICROSCOPE, TELESCOPE;
    fun accepts(instrument:Instrument)=when(this){
        ALL->true;MICROSCOPE->instrument==Instrument.Microscope;TELESCOPE->instrument==Instrument.Telescope
    }
}
object LaboratoryRecord {
    const val MAX_NOTE_UNITS=500
    /**
     * Keeps whole user-perceived characters within [MAX_NOTE_UNITS] UTF-16 units, matching iOS
     * (shared/conformance/app_logic.json, note_bounding). Never splits a surrogate pair or
     * separates a combining accent from its base letter.
     */
    fun boundedNote(text:String,maxUnits:Int=MAX_NOTE_UNITS):String {
        if(text.length<=maxUnits)return text
        val breaks=java.text.BreakIterator.getCharacterInstance()
        breaks.setText(text)
        var end=0
        while(true){
            val next=breaks.next()
            if(next==java.text.BreakIterator.DONE||next>maxUnits)break
            end=next
        }
        return text.substring(0,end)
    }
    fun history(items:List<Observation>,filter:LaboratoryFilter)=items.filter{filter.accepts(it.instrument)}.sortedWith(compareByDescending<Observation>{it.createdMillis}.thenBy{it.id})
    fun report(item:Observation,note:String):String = listOf(
        "DRAFT — NOT A VALIDATED SCIENTIFIC REPORT",
        "Observation ID: ${item.id}",
        "Instrument: ${item.instrument.name}",
        "Stored timestamp (epoch ms): ${item.createdMillis}; sensor time unverified",
        "Source: local stored original; capture provenance unverified",
        "Algorithm: no reconstruction or scientific processing performed by this draft",
        "Scientific measurements: unavailable",
        "User note (unverified):",
        boundedNote(note)
    ).joinToString("\n")
}
