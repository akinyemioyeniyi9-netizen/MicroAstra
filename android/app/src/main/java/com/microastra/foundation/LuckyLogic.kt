package com.microastra.foundation

/**
 * B26 rules shared with iOS through shared/conformance/lucky_logic.json: result wording and the provenance record of
 * a lucky stack. Pure logic. Gate R9-02: single-frame versus stacked noise is reported for every result, as estimates.
 */
data class LuckyRecord(val keepPercent: Int, val referenceFrame: Int, val framesUsed: List<Int>, val noiseReference: Double, val noiseStack: Double) {
    /** Fixed key order; noise as fixed-point strings so both apps write the same bytes. */
    fun json(): String = "{\"keep_percent\":$keepPercent,\"reference_frame\":$referenceFrame," +
        "\"frames_used\":${framesUsed.joinToString(",", "[", "]")}," +
        "\"noise_reference\":\"${ScaleMeasurement.fixed(noiseReference, 2)}\",\"noise_stack\":\"${ScaleMeasurement.fixed(noiseStack, 2)}\"}"
}

object LuckySummary {
    fun message(status: Int, frames: Int, selected: Int, stacked: Int, referenceFrame: Int, noiseReference: Double, noiseStack: Double, width: Int, height: Int): String {
        if (status != EngineBridge.OK) {
            return "Fewer than two of the sharpest frames could be aligned (too little detail, or the target moved more than 48 px), so nothing was stacked. The originals are kept as captured."
        }
        val left = selected - stacked
        val leftOut = if (left > 0) " $left of the sharpest frames could not be aligned and ${if (left == 1) "was" else "were"} left out." else ""
        return "Stacked the sharpest $stacked of $frames frames on this device, aligned to frame ${referenceFrame + 1}. " +
            "Noise estimate ${ScaleMeasurement.fixed(noiseReference, 1)} → ${ScaleMeasurement.fixed(noiseStack, 1)} grey levels. " +
            "Grey working copy, $width × $height px.$leftOut"
    }
}
