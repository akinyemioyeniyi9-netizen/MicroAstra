package com.microastra.foundation

enum class ImageOrigin(val label:String){
    CAPTURED("Captured — provenance unverified"),
    RECONSTRUCTED("Reconstructed — unavailable"),
    INFERRED("Inferred — unavailable"),
    EXTERNAL_REFERENCE("External reference — not an observation"),
    SYNTHETIC("Synthetic practice — not an observation"),
    LOCAL_UNVERIFIED("Local stored original — capture provenance unverified")
}
enum class ScientificOutput { RESOLUTION, OPTICAL_CALIBRATION, LENGTH, ANGLE, UNCERTAINTY, SUPPORTED_DETAIL, CONFIDENCE_MAP }
object ScientificIntegrity {
    // No user-entered evidence, hash or image class establishes physical calibration.
    fun outputAvailable(output:ScientificOutput,origin:ImageOrigin):Boolean =
        when(output){
            ScientificOutput.RESOLUTION,ScientificOutput.OPTICAL_CALIBRATION,ScientificOutput.LENGTH,
            ScientificOutput.ANGLE,ScientificOutput.UNCERTAINTY,ScientificOutput.SUPPORTED_DETAIL,
            ScientificOutput.CONFIDENCE_MAP -> false
        }
    fun origin(selected:Boolean)=if(selected)ImageOrigin.LOCAL_UNVERIFIED else ImageOrigin.SYNTHETIC
    const val MAX_INSPECTION_BYTES=32L*1024*1024
}
data class IntegritySnapshot(val length:Long,val sha256:String,val createdMillis:Long,val instrument:Instrument)
