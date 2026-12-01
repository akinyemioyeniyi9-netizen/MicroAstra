package com.microastra.foundation

// Read-only hardware report, not an assertion of validated capture performance.
enum class Reported { REPORTED, NOT_REPORTED, UNKNOWN }
enum class OriginalFormat { JPEG, DNG }
data class NumericRange(val min: Double, val max: Double) {
    init { require(min.isFinite() && max.isFinite() && min >= 0 && max >= min) }
    fun contains(value: Double) = value.isFinite() && value in min..max
}
data class CameraProfile(
    val id: String, val label: String, val jpeg: Reported, val raw: Reported,
    val burst: Reported, val focus: NumericRange?, val focusUnit: String,
    val iso: NumericRange?, val exposureNs: NumericRange?, val focalLengthsMm: List<Double>
)
data class CaptureRequestPlan(
    val cameraId: String, val preferRaw: Boolean = false, val frames: Int = 1,
    val focus: Double? = null, val iso: Double? = null, val exposureNs: Double? = null
)
data class PlanReview(val format: OriginalFormat?, val issues: List<String>, val notes: List<String>) {
    // Planning never authorises capture.
    val valid: Boolean get() = format != null && issues.isEmpty()
}
object AdvancedCapturePlan {
    const val MAX_RESEARCH_FRAMES = 8 // B2 provisional workload bound, not a camera guarantee.
    fun review(profile: CameraProfile, request: CaptureRequestPlan): PlanReview {
        val issues=mutableListOf<String>(); val notes=mutableListOf<String>()
        if(request.cameraId!=profile.id)issues+="Selected lens is unavailable."
        if(request.frames !in 1..MAX_RESEARCH_FRAMES)issues+="Frame count outside provisional research budget."
        if(request.frames>1 && profile.burst!=Reported.REPORTED)issues+="Burst capability is not reported; select one frame."
        if(request.focus!=null && profile.focus?.contains(request.focus)!=true)issues+="Manual focus unavailable or outside reported range."
        if((request.iso==null)!=(request.exposureNs==null))issues+="Supply both ISO and exposure, or use automatic exposure."
        if(request.iso!=null && (profile.iso?.contains(request.iso)!=true || request.iso<=0.0 || request.iso%1.0!=0.0))issues+="ISO unavailable or outside reported integer range."
        if(request.exposureNs!=null && (profile.exposureNs?.contains(request.exposureNs)!=true || request.exposureNs<=0.0 || request.exposureNs%1.0!=0.0))issues+="Exposure unavailable or outside reported range."
        val format=when {
            request.preferRaw && profile.raw==Reported.REPORTED -> OriginalFormat.DNG
            profile.jpeg==Reported.REPORTED -> OriginalFormat.JPEG
            else -> null
        }
        if(request.preferRaw && format==OriginalFormat.JPEG)notes+="RAW not confirmed; proposed fallback is original processed JPEG, not RAW."
        if(format==null)issues+="No supported original format reported."
        if(request.frames>1)notes+="Stream combination, timing and memory budget still require device validation."
        return PlanReview(format,issues,notes)
    }
}
data class FrameProvenance(
    val cameraId:String, val format:OriginalFormat, val width:Int, val height:Int,
    val sensorTimestampNs:Long?, val exposureNs:Long?, val iso:Double?, val focus:Double?,
    val focusUnit:String, val focalLengthMm:Double?, val clockDomain:String,
    val frameIndex:Int, val frameCount:Int
) {
    init {
        require(cameraId.isNotBlank() && width>0 && height>0 && clockDomain.isNotBlank())
        require(sensorTimestampNs==null || sensorTimestampNs>=0)
        require(exposureNs==null || exposureNs>0)
        require(iso==null || (iso.isFinite() && iso>0))
        require(focus==null || (focus.isFinite() && focus>=0 && focusUnit.isNotBlank()))
        require(focalLengthMm==null || (focalLengthMm.isFinite() && focalLengthMm>0))
        require(frameCount in 1..AdvancedCapturePlan.MAX_RESEARCH_FRAMES && frameIndex in 0 until frameCount)
    }
}
