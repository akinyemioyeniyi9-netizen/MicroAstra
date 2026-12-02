package com.microastra.foundation
import org.junit.Assert.*
import org.junit.Test
class BrandMotionTest {
    @Test fun systemRemoveAnimationsReduces(){assertTrue(MotionPolicy.reduced(0f));assertTrue(MotionPolicy.reduced(Float.NaN));assertFalse(MotionPolicy.reduced(1f));assertFalse(MotionPolicy.reduced(0.5f))}
    @Test fun reducedTransitionsAreInstant(){assertEquals(0,MotionPolicy.transitionMs(0f));assertEquals(BrandMotion.SCREEN_TRANSITION_MS,MotionPolicy.transitionMs(1f));assertEquals(BrandMotion.SCREEN_TRANSITION_MS*2,MotionPolicy.transitionMs(10f))}
    @Test fun launchStartsEmptyAndEndsComplete(){
        val start=LaunchTimeline.frame(0f);assertEquals(0f,start.cell,0f);assertEquals(0f,start.near,0f);assertEquals(0f,start.star,0f);assertEquals(0f,start.wordmark,0f)
        val end=LaunchTimeline.complete;assertEquals(1f,end.cell,0f);assertEquals(1f,end.near,0f);assertEquals(1f,end.lens,0f);assertEquals(1f,end.far,0f);assertEquals(1f,end.star,0f);assertEquals(1f,end.wordmark,0f)
        assertEquals(end,LaunchTimeline.frame(1e9f));assertEquals(start,LaunchTimeline.frame(-5f));assertEquals(start,LaunchTimeline.frame(Float.NaN))
    }
    @Test fun launchPhasesAreMonotonic(){
        var prev=LaunchTimeline.frame(0f)
        for(t in 0..BrandMotion.LAUNCH_TOTAL_MS step 50){val f=LaunchTimeline.frame(t.toFloat());assertTrue(f.cell>=prev.cell&&f.near>=prev.near&&f.lens>=prev.lens&&f.far>=prev.far&&f.star>=prev.star&&f.wordmark>=prev.wordmark);prev=f}
    }
    @Test fun lightReachesTheLensBeforeFocusing(){
        for(t in 0..BrandMotion.LAUNCH_TOTAL_MS step 25){val f=LaunchTimeline.frame(t.toFloat());if(f.far>0f)assertTrue(f.near>0f);if(f.star>0f)assertTrue(f.far>0f)}
    }
    @Test fun lensFacesMeetAtTheTips(){
        val off=BrandGeometry.LENS_RADIUS-BrandGeometry.LENS_T
        assertEquals(BrandGeometry.LENS_RADIUS*BrandGeometry.LENS_RADIUS,off*off+BrandGeometry.LENS_H*BrandGeometry.LENS_H,1e-3f)
    }
}
