package com.microastra.foundation
import org.junit.Assert.*
import org.junit.Test
class TelescopeDisplayTest {
    @Test fun zoomAndPanBounds(){val d=TelescopeDisplay();assertEquals(d,d.pan(1f,1f));val z=d.zoomBy(100f);assertEquals(4f,z.zoom,0f);assertEquals(1.5f,z.pan(100f,0f).x,0f);assertEquals(-1.5f,z.pan(0f,-100f).y,0f);assertEquals(d,z.pan(100f,-100f).zoomBy(-100f))}
    @Test fun fitResetCanonicalisesSignedZero(){
        val initial=TelescopeDisplay()
        val enlarged=initial.zoomBy(3f)
        for(dx in listOf(-100f,0f,100f))for(dy in listOf(-100f,0f,100f)){
            val reset=enlarged.pan(dx,dy).zoomBy(-3f)
            assertEquals(initial,reset)
            assertEquals(0,reset.x.toRawBits())
            assertEquals(0,reset.y.toRawBits())
            assertEquals(initial,initial.pan(dx,dy))
        }
    }
    @Test fun invalidValuesRejected(){assertThrows(IllegalArgumentException::class.java){TelescopeDisplay(Float.NaN)};assertThrows(IllegalArgumentException::class.java){TelescopeDisplay(1f,0.1f,0f)};assertThrows(IllegalArgumentException::class.java){TelescopeDisplay().pan(Float.POSITIVE_INFINITY,0f)};assertThrows(IllegalArgumentException::class.java){TelescopeDisplay().zoomBy(Float.NaN)}}
    @Test fun planningNeverEnablesLive(){for(target in TelescopeTarget.entries)for(ack in listOf(false,true)){assertEquals(target==TelescopeTarget.TERRESTRIAL&&ack,TelescopeSafety.eligibleForPlanning(target,ack));assertFalse(TelescopeSafety.liveAvailable())}}
}
