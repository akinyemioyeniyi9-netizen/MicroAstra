package com.microastra.foundation
import org.junit.Assert.*
import org.junit.Test
// Plan review cases live in shared/conformance/app_logic.json (SharedConformanceTest); these add NaN inputs.
class AdvancedCapturePlanTest {
    private val profile=CameraProfile("rear","Rear",Reported.REPORTED,Reported.REPORTED,Reported.REPORTED,NumericRange(0.0,8.0),"dioptres",NumericRange(100.0,800.0),NumericRange(1000.0,10000000.0),listOf(4.0))
    @Test fun nanFocusRejected(){assertFalse(AdvancedCapturePlan.review(profile,CaptureRequestPlan("rear",focus=Double.NaN)).valid)}
    @Test fun provenanceRejectsFabricatedValues(){assertThrows(IllegalArgumentException::class.java){FrameProvenance("rear",OriginalFormat.DNG,1,1,-1,null,null,null,"",null,"unknown",0,1)}}
}
