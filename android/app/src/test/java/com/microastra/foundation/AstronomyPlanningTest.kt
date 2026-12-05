package com.microastra.foundation
import org.junit.Assert.*
import org.junit.Test
// Eligibility, limitations and restrictions are covered by SharedConformanceTest (shared with iOS).
class AstronomyPlanningTest {
    @Test fun countBounds(){assertThrows(IllegalArgumentException::class.java){AstronomyPlan(frames=0)};assertThrows(IllegalArgumentException::class.java){AstronomyPlan(frames=9)};assertEquals(8,AstronomyPlan(frames=8).frames)}
}
