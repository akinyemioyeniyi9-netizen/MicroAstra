package com.microastra.foundation

enum class MicroscopyOperation { FOCUS_STACK, MACRO_RECONSTRUCTION, OPTICAL_CORRECTION, EXTENDED_DEPTH, SCALE_BAR, MEASUREMENT, STRUCTURE_ANALYSIS, CELL_COUNT, MICROSTRUCTURE_3D }
enum class EvidenceState { NOT_AVAILABLE, PRESENT_UNVERIFIED }
// User-entered research planning information can never confer verified status.
data class MicroscopyEvidence(
    val original:EvidenceState=EvidenceState.NOT_AVAILABLE,
    val geometry:EvidenceState=EvidenceState.NOT_AVAILABLE,
    val focus:EvidenceState=EvidenceState.NOT_AVAILABLE,
    val scaleReference:EvidenceState=EvidenceState.NOT_AVAILABLE,
    val uncertainty:EvidenceState=EvidenceState.NOT_AVAILABLE,
    val resolvedStructures:EvidenceState=EvidenceState.NOT_AVAILABLE,
    val multipleViews:EvidenceState=EvidenceState.NOT_AVAILABLE
)
object MicroscopyReadiness {
    fun missing(op:MicroscopyOperation,e:MicroscopyEvidence):List<String>{
        val fields=mutableListOf("Original capture provenance" to e.original,"Capture geometry" to e.geometry,"Focus evidence" to e.focus)
        if(op in setOf(MicroscopyOperation.SCALE_BAR,MicroscopyOperation.MEASUREMENT,MicroscopyOperation.STRUCTURE_ANALYSIS,MicroscopyOperation.CELL_COUNT,MicroscopyOperation.MICROSTRUCTURE_3D)){
            fields+= "Known-scale reference" to e.scaleReference
            fields+= "Uncertainty evidence" to e.uncertainty
        }
        if(op in setOf(MicroscopyOperation.STRUCTURE_ANALYSIS,MicroscopyOperation.CELL_COUNT,MicroscopyOperation.MICROSTRUCTURE_3D))fields+="Resolved structure evidence" to e.resolvedStructures
        if(op in setOf(MicroscopyOperation.FOCUS_STACK,MicroscopyOperation.EXTENDED_DEPTH,MicroscopyOperation.MICROSTRUCTURE_3D))fields+="Multiple views or focus-plane evidence" to e.multipleViews
        return fields.filter{it.second==EvidenceState.NOT_AVAILABLE}.map{it.first}
    }
    // No trusted calibration, validated resolution, algorithm or device verification exists.
    fun available(op:MicroscopyOperation):Boolean=when(op){
        MicroscopyOperation.FOCUS_STACK,MicroscopyOperation.MACRO_RECONSTRUCTION,MicroscopyOperation.OPTICAL_CORRECTION,MicroscopyOperation.EXTENDED_DEPTH,MicroscopyOperation.SCALE_BAR,MicroscopyOperation.MEASUREMENT,MicroscopyOperation.STRUCTURE_ANALYSIS,MicroscopyOperation.CELL_COUNT,MicroscopyOperation.MICROSTRUCTURE_3D -> false
    }
}
object MicroscopyNote {
    const val MAX_LENGTH=500
    fun bounded(text:String):String {
        // Bound UTF-16 storage without leaving a split surrogate pair.
        val value=text.take(MAX_LENGTH)
        return if(value.lastOrNull()?.isHighSurrogate()==true)value.dropLast(1)else value
    }
}
