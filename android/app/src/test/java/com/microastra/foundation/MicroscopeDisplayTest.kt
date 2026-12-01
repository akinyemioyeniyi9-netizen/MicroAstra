package com.microastra.foundation
import org.junit.Assert.*
import org.junit.Test
class MicroscopeDisplayTest {
    @Test fun initialAndBounds(){val d=MicroscopeDisplay();assertEquals(1f,d.zoom,0f);assertEquals(1f,d.contrast,0f);assertEquals(4f,d.zoomBy(100f).zoom,0f);assertEquals(1f,d.zoomBy(-100f).zoom,0f);assertEquals(1.25f,d.contrastBy(100f).contrast,0f);assertEquals(0.75f,d.contrastBy(-100f).contrast,0f)}
    @Test fun invalidPreferences(){assertThrows(IllegalArgumentException::class.java){MicroscopeDisplay(Float.NaN)};assertThrows(IllegalArgumentException::class.java){MicroscopeDisplay(1f,Float.POSITIVE_INFINITY)};assertThrows(IllegalArgumentException::class.java){MicroscopeDisplay().zoomBy(Float.NaN)};assertThrows(IllegalArgumentException::class.java){MicroscopeDisplay().contrastBy(Float.NEGATIVE_INFINITY)}}
    @Test fun immutableSource(){val d=MicroscopeDisplay();val changed=d.zoomBy(0.25f).contrastBy(0.125f);assertEquals(1f,d.zoom,0f);assertEquals(1f,d.contrast,0f);assertEquals(1.25f,changed.zoom,0f);assertEquals(1.125f,changed.contrast,0f)}
}
