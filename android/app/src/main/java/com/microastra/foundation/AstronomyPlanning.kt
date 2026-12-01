package com.microastra.foundation

enum class AstronomyTarget(val label:String) {
    MOON("Moon"), STAR_FIELD("Star field"), SATURN_RINGS("Saturn's rings"), GALAXY("Distant galaxy"), SOLAR("Sun"), UNKNOWN("Unknown")
}
enum class AstronomyOperation(val label:String) {
    NIGHT_CAPTURE("Night imaging"), EXPOSURE_STACK("Exposure stacking"), LUCKY_IMAGING("Lucky imaging"),
    STAR_ALIGNMENT("Star alignment"), SKY_MAPPING("Sky mapping"), IDENTIFICATION("Planet / constellation identification"),
    TRACKING("Computational tracking"), ANGULAR_MEASUREMENT("Angular measurement"), LUNAR_IMAGING("Lunar imaging"),
    BLUR_CORRECTION("Atmospheric blur correction"), SIGNAL_ACCUMULATION("Adaptive signal accumulation")
}
data class AstronomyPlan(val target:AstronomyTarget=AstronomyTarget.UNKNOWN,val frames:Int=1,val acknowledged:Boolean=false){
    init{require(frames in 1..AdvancedCapturePlan.MAX_RESEARCH_FRAMES)}
    fun eligibleForPlanning():Boolean=acknowledged&&target in setOf(AstronomyTarget.MOON,AstronomyTarget.STAR_FIELD,AstronomyTarget.SATURN_RINGS,AstronomyTarget.GALAXY)
    fun limitations():String=when(target){
        AstronomyTarget.MOON->"Lunar detail and actual optical resolution require device verification."
        AstronomyTarget.STAR_FIELD->"Point detection, alignment and identification require trusted references and validated capture."
        AstronomyTarget.SATURN_RINGS->"Saturn's rings are generally not resolvable with unaided smartphone optics; no resolution promised."
        AstronomyTarget.GALAXY->"Detailed distant galaxies are not reliably resolvable with unaided smartphone optics."
        AstronomyTarget.SOLAR->"Solar observation excluded. Warnings do not provide physical protection."
        AstronomyTarget.UNKNOWN->"Unknown target: observation planning unavailable."
    }
}
object AstronomyReadiness {
    // Research checklist only; these are requirements, not validated evidence or a complete protocol.
    fun requirements(op:AstronomyOperation):List<String>{
        val common=listOf("Validated device and original provenance","Safe non-solar conditions")
        return common+when(op){
            AstronomyOperation.NIGHT_CAPTURE,AstronomyOperation.LUNAR_IMAGING->listOf("Matched single-exposure originals","Device-specific optical and exposure evidence")
            AstronomyOperation.EXPOSURE_STACK,AstronomyOperation.LUCKY_IMAGING,AstronomyOperation.SIGNAL_ACCUMULATION->listOf("Independent aligned exposures","Matched single-exposure baseline","Noise, artifacts and uncertainty")
            AstronomyOperation.STAR_ALIGNMENT,AstronomyOperation.SKY_MAPPING,AstronomyOperation.IDENTIFICATION,AstronomyOperation.TRACKING->listOf("Trusted astronomical reference and time","Validated orientation and intrinsics","Alignment residuals and uncertainty")
            AstronomyOperation.ANGULAR_MEASUREMENT->listOf("Calibrated camera intrinsics and orientation","Known angular reference","Measurement uncertainty")
            AstronomyOperation.BLUR_CORRECTION->listOf("Recoverable blur evidence","Independent reference","Artifacts and uncertainty")
        }
    }
    fun available(op:AstronomyOperation):Boolean=when(op){
        AstronomyOperation.NIGHT_CAPTURE,AstronomyOperation.EXPOSURE_STACK,AstronomyOperation.LUCKY_IMAGING,AstronomyOperation.STAR_ALIGNMENT,AstronomyOperation.SKY_MAPPING,AstronomyOperation.IDENTIFICATION,AstronomyOperation.TRACKING,AstronomyOperation.ANGULAR_MEASUREMENT,AstronomyOperation.LUNAR_IMAGING,AstronomyOperation.BLUR_CORRECTION,AstronomyOperation.SIGNAL_ACCUMULATION->false
    }
}
