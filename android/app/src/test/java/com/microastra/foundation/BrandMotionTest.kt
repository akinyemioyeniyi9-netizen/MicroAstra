package com.microastra.foundation
import org.junit.Assert.*
import org.junit.Test
class BrandMotionTest {
    @Test fun systemRemoveAnimationsAlwaysReduces(){assertTrue(MotionPolicy.reduced(0f,false));assertTrue(MotionPolicy.reduced(Float.NaN,false));assertTrue(MotionPolicy.reduced(1f,true));assertFalse(MotionPolicy.reduced(1f,false))}
    @Test fun reducedTransitionsAreInstant(){assertEquals(0,MotionPolicy.transitionMs(0f,false));assertEquals(0,MotionPolicy.transitionMs(1f,true));assertEquals(BrandMotion.SCREEN_TRANSITION_MS,MotionPolicy.transitionMs(1f,false));assertEquals(BrandMotion.SCREEN_TRANSITION_MS*2,MotionPolicy.transitionMs(10f,false))}
    @Test fun launchStartsEmptyAndEndsComplete(){
        val start=LaunchTimeline.frame(0f);assertEquals(0f,start.aperture,0f);assertEquals(0f,start.star,0f);assertEquals(0f,start.wordmark,0f)
        val end=LaunchTimeline.complete;assertEquals(1f,end.aperture,0f);assertEquals(1f,end.ticks,0f);assertEquals(1f,end.star,0f);assertEquals(1f,end.sweep,0f);assertEquals(1f,end.wordmark,0f)
        assertEquals(end,LaunchTimeline.frame(1e9f));assertEquals(start,LaunchTimeline.frame(-5f));assertEquals(start,LaunchTimeline.frame(Float.NaN))
    }
    @Test fun launchPhasesAreMonotonic(){
        var prev=LaunchTimeline.frame(0f)
        for(t in 0..BrandMotion.LAUNCH_TOTAL_MS step 50){val f=LaunchTimeline.frame(t.toFloat());assertTrue(f.aperture>=prev.aperture&&f.ticks>=prev.ticks&&f.star>=prev.star&&f.wordmark>=prev.wordmark);prev=f}
    }
}
