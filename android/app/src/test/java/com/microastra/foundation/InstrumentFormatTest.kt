package com.microastra.foundation

import org.junit.Assert.assertEquals
import org.junit.Test

class InstrumentFormatTest {
    @Test fun zoomShowsOneDecimal() {
        assertEquals("1.0×", InstrumentFormat.zoom(1f))
        assertEquals("2.5×", InstrumentFormat.zoom(2.5f))
        assertEquals("4.0×", InstrumentFormat.zoom(4f))
    }
    @Test fun percentRounds() {
        assertEquals("75%", InstrumentFormat.percent(0.75f))
        assertEquals("106%", InstrumentFormat.percent(1.0625f))
    }
    @Test fun exposureUsesReadableUnitsAndThreeSignificantFigures() {
        assertEquals("13.7 µs", InstrumentFormat.exposure(13_671.875))
        assertEquals("1 s", InstrumentFormat.exposure(1e9))
        assertEquals("33.3 ms", InstrumentFormat.exposure(33_333_333.0))
        assertEquals("500 ns", InstrumentFormat.exposure(500.0))
    }
    @Test fun isoIsWhole() { assertEquals("ISO 50", InstrumentFormat.iso(49.6)) }
    @Test fun bytesAreDecimal() {
        assertEquals("999 bytes", InstrumentFormat.bytes(999))
        assertEquals("2.4 MB", InstrumentFormat.bytes(2_412_345))
        assertEquals("12 KB", InstrumentFormat.bytes(12_000))
    }
}
