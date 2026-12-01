package com.microastra.foundation
import org.junit.Assert.*
import org.junit.Test
class AstronomyPlanningTest {
    @Test fun nonSolarPlanningOnly(){for(t in AstronomyTarget.entries)for(ack in listOf(false,true)){assertEquals(ack&&t!=AstronomyTarget.SOLAR&&t!=AstronomyTarget.UNKNOWN,AstronomyPlan(t,1,ack).eligibleForPlanning())}}
    @Test fun countBounds(){assertThrows(IllegalArgumentException::class.java){AstronomyPlan(frames=0)};assertThrows(IllegalArgumentException::class.java){AstronomyPlan(frames=9)};assertEquals(8,AstronomyPlan(frames=8).frames)}
    @Test fun operationsAlwaysRestricted(){for(op in AstronomyOperation.entries){assertFalse(AstronomyReadiness.available(op));assertTrue(AstronomyReadiness.requirements(op).contains("Validated device and original provenance"))}}
    @Test fun angularNeedsCalibration(){assertTrue(AstronomyReadiness.requirements(AstronomyOperation.ANGULAR_MEASUREMENT).contains("Calibrated camera intrinsics and orientation"))}
    @Test fun stackingNeedsBaseline(){assertTrue(AstronomyReadiness.requirements(AstronomyOperation.EXPOSURE_STACK).contains("Matched single-exposure baseline"))}
}
