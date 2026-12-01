package com.microastra.foundation
import org.junit.Assert.*
import org.junit.Test
class AdvancedCapturePlanTest {
    private val profile=CameraProfile("rear","Rear",Reported.REPORTED,Reported.REPORTED,Reported.REPORTED,NumericRange(0.0,8.0),"dioptres",NumericRange(100.0,800.0),NumericRange(1000.0,10000000.0),listOf(4.0))
    @Test fun validRawPlan(){val r=AdvancedCapturePlan.review(profile,CaptureRequestPlan("rear",true,8,4.0,400.0,10000.0));assertTrue(r.valid);assertEquals(OriginalFormat.DNG,r.format)}
    @Test fun unknownRawFallsBackExplicitly(){val r=AdvancedCapturePlan.review(profile.copy(raw=Reported.UNKNOWN),CaptureRequestPlan("rear",true));assertEquals(OriginalFormat.JPEG,r.format);assertTrue(r.notes.isNotEmpty())}
    @Test fun unsupportedBurstRejected(){assertFalse(AdvancedCapturePlan.review(profile.copy(burst=Reported.UNKNOWN),CaptureRequestPlan("rear",frames=2)).valid)}
    @Test fun invalidNumbersAndLensRejected(){for(q in listOf(CaptureRequestPlan("other"),CaptureRequestPlan("rear",frames=9),CaptureRequestPlan("rear",focus=Double.NaN),CaptureRequestPlan("rear",iso=100.0),CaptureRequestPlan("rear",iso=100.5,exposureNs=10000.0),CaptureRequestPlan("rear",focus=9.0)))assertFalse(AdvancedCapturePlan.review(profile,q).valid)}
    @Test fun noOriginalRejects(){assertFalse(AdvancedCapturePlan.review(profile.copy(jpeg=Reported.UNKNOWN,raw=Reported.UNKNOWN),CaptureRequestPlan("rear",true)).valid)}
    @Test fun provenanceRejectsFabricatedValues(){assertThrows(IllegalArgumentException::class.java){FrameProvenance("rear",OriginalFormat.DNG,1,1,-1,null,null,null,"",null,"unknown",0,1)}}
    @Test fun fractionalNanosecondsRejected(){
        assertFalse(AdvancedCapturePlan.review(profile,CaptureRequestPlan("rear",iso=100.0,exposureNs=1000.5)).valid)
    }
}
