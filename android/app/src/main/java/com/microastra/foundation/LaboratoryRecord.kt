package com.microastra.foundation

enum class LaboratoryFilter { ALL, MICROSCOPE, TELESCOPE;
    fun accepts(instrument:Instrument)=when(this){
        ALL->true;MICROSCOPE->instrument==Instrument.Microscope;TELESCOPE->instrument==Instrument.Telescope
    }
}
object LaboratoryRecord {
    const val MAX_NOTE_UNITS=500
    fun boundedNote(text:String):String {
        val prefix=text.take(MAX_NOTE_UNITS)
        return if(prefix.lastOrNull()?.isHighSurrogate()==true)prefix.dropLast(1) else prefix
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
