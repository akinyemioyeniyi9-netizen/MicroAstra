package com.microastra.foundation
import org.junit.Assert.*
import org.junit.Test
/** Regression for the PR 17 audit: while a camera runs, preview and capture must be visible together without scrolling. */
class CaptureLayoutTest {
    @Test fun modeSwitchesAsSoonAsCameraStarts() {
        assertEquals(CaptureLayout.Mode.BROWSE, CaptureLayout.mode(active = false, starting = false))
        assertEquals(CaptureLayout.Mode.CAMERA, CaptureLayout.mode(active = false, starting = true))
        assertEquals(CaptureLayout.Mode.CAMERA, CaptureLayout.mode(active = true, starting = false))
    }
    @Test fun previewAndShutterFitOnCommonPhones() {
        // Visible heights under the top bar: 360x640 compact, Pixel 7 class, large phone. Banner up to font scale 2.
        for (available in listOf(520f, 760f, 830f)) for (banner in listOf(64f, 118f, 150f)) {
            assertTrue("$available $banner", CaptureLayout.fitsWithoutScrolling(available, banner))
            val preview = CaptureLayout.previewHeight(available, banner)
            assertTrue(preview >= CaptureLayout.MINIMUM_PREVIEW)
            assertEquals(available, banner + preview + CaptureLayout.BAR + 2 * CaptureLayout.SPACING, .5f)
        }
    }
    @Test fun shutterMeetsTouchTargetAndBarHoldsIt() {
        assertTrue(CaptureLayout.SHUTTER >= 48f)
        assertTrue(CaptureLayout.BAR >= CaptureLayout.SHUTTER)
    }
    @Test fun tooSmallOrInvalidSpaceIsReportedNotHidden() {
        assertFalse(CaptureLayout.fitsWithoutScrolling(300f, 120f))
        assertFalse(CaptureLayout.fitsWithoutScrolling(Float.NaN, 60f))
        assertEquals(CaptureLayout.MINIMUM_PREVIEW, CaptureLayout.previewHeight(-1f, 60f), 0f)
    }
}
