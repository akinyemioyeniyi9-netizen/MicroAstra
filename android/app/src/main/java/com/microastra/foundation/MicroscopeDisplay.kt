package com.microastra.foundation

// View-only preferences. Never a physical magnification, optical resolution or specimen measurement.
data class MicroscopeDisplay(val zoom:Float=1f,val contrast:Float=1f) {
    init { require(zoom.isFinite() && zoom in 1f..4f && contrast.isFinite() && contrast in 0.75f..1.25f) }
    fun zoomBy(delta:Float):MicroscopeDisplay {
        require(delta.isFinite())
        return copy(zoom=(zoom+delta).coerceIn(1f,4f))
    }
    fun contrastBy(delta:Float):MicroscopeDisplay {
        require(delta.isFinite())
        return copy(contrast=(contrast+delta).coerceIn(0.75f,1.25f))
    }
}
