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

    private fun round4(v: Double) = (v * 10_000).roundToInt() / 10_000.0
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
