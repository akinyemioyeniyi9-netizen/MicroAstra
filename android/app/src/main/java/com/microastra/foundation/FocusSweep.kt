package com.microastra.foundation

import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * B21 capture plans shared with iOS through shared/conformance/focus_video_logic.json.
 *
 * Focus sweep: N focus positions evenly spaced between two ends, used to capture a focus stack.
 * Android Camera2 uses diopters (LENS_FOCUS_DISTANCE, 0 = infinity); iOS uses a normalised lens
 * position (0..1). Both are evenly spaced in their own unit; neither is a calibrated distance.
 *
 * Video: bounded recording for the microscope (Gate R6-04): no audio, a duration cap, and a
 * storage budget that must leave free space for the system.
 */
object FocusSweep {
    const val MIN_FRAMES = 2
    const val MAX_FRAMES = 16

    /** Evenly spaced positions from `start` to `end` inclusive, rounded to 4 decimals. Empty if count is out of range. */
    fun positions(start: Double, end: Double, count: Int): List<Double> {
        if (count !in MIN_FRAMES..MAX_FRAMES || !start.isFinite() || !end.isFinite()) return emptyList()
        return (0 until count).map { i -> round4(start + (end - start) * i / (count - 1)) }
    }

    /** Android: sweep from the closest focus (minimumFocusDiopters) towards `farDiopters`, clamped to the lens range. */
    fun androidDiopters(minimumFocusDiopters: Double, farDiopters: Double, count: Int): List<Double> {
        if (minimumFocusDiopters <= 0.0) return emptyList() // fixed-focus lens: no manual sweep possible
        return positions(minimumFocusDiopters, min(max(farDiopters, 0.0), minimumFocusDiopters), count)
    }

    /**
     * Sweep of [count] positions centred on the current focus [centre], [halfWidth] either side, clamped to the lens
     * range and ordered from the [nearest] end to the [farthest] end (whichever unit the platform uses). Empty if the
     * count is out of range or the half width is not positive.
     */
    fun around(centre: Double, nearest: Double, farthest: Double, halfWidth: Double, count: Int): List<Double> {
        if (!(halfWidth > 0.0) || !centre.isFinite() || !nearest.isFinite() || !farthest.isFinite()) return emptyList()
        val lo = min(nearest, farthest)
        val hi = max(nearest, farthest)
        val toNear = if (nearest >= farthest) 1.0 else -1.0
        val c = centre.coerceIn(lo, hi)
        return positions((c + toNear * halfWidth).coerceIn(lo, hi), (c - toNear * halfWidth).coerceIn(lo, hi), count)
    }

    private fun round4(v: Double) = (v * 10_000).roundToInt() / 10_000.0
}

/** B21 wording for a focus-stacked result, shared with iOS through focus_video_logic.json. */
object FocusSummary {
    /** Number of distinct frames that supplied at least one pixel, from the engine's index map (255 = undetermined). */
    fun framesUsed(index: ByteArray, frameCount: Int): Int {
        val seen = BooleanArray(frameCount)
        for (b in index) { val v = b.toInt() and 255; if (v < frameCount) seen[v] = true }
        return seen.count { it }
    }

    fun message(frames: Int, used: Int, undeterminedFraction: Double, width: Int, height: Int): String {
        val percent = (undeterminedFraction * 100).roundToInt()
        val detail = if (percent > 0) " $percent % of the image had too little detail in every frame and is taken from the sharpest overall frame." else ""
        return "Focus-stacked $frames frames on this device; $used contributed sharp detail. Grey working copy, $width × $height px.$detail"
    }
}

object VideoPolicy {
    const val MAX_SECONDS = 60
    const val RESERVE_BYTES = 500L * 1024 * 1024

    /** Bytes a recording of `seconds` at `bitsPerSecond` will need (video only, no audio). */
    fun estimatedBytes(bitsPerSecond: Long, seconds: Int): Long = bitsPerSecond / 8 * seconds

    /** Longest allowed recording given free storage: capped at MAX_SECONDS, 0 if it cannot start. */
    fun allowedSeconds(bitsPerSecond: Long, freeBytes: Long): Int {
        if (bitsPerSecond <= 0) return 0
        val usable = freeBytes - RESERVE_BYTES
        if (usable <= 0) return 0
        return min(MAX_SECONDS.toLong(), usable / (bitsPerSecond / 8)).toInt()
    }
}
