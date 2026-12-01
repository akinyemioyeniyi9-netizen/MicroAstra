package com.microastra.foundation

/**
 * MicroAstra brand tokens. Values mirror design/tokens.json; design/check_design.py fails CI if they drift.
 * Pure Kotlin (no Android types) so the motion policy can be unit-tested on the JVM.
 */
object BrandPalette {
    const val ABYSS = 0xFF07090FL
    const val VOID = 0xFF10131CL
    const val NEBULA = 0xFF181C29L
    const val LUMEN = 0xFFEEF1F7L
    const val MIST = 0xFFF6F7FBL
    const val WHITE = 0xFFFFFFFFL
    const val INK = 0xFF0B0E16L
    const val HAZE = 0xFFA9B1C3L
    const val SLATE = 0xFF525A6BL
    const val MICRO_DARK = 0xFF45E0C8L
    const val MICRO_LIGHT = 0xFF00786BL
    const val COSMIC_DARK = 0xFFA99BFFL
    const val COSMIC_LIGHT = 0xFF5B45D6L
    const val HAIRLINE_DARK = 0xFF2A3042L
    const val HAIRLINE_LIGHT = 0xFFDDE1EAL
}

/** Mark geometry on a 100-unit grid; mirrors design/brand_geometry.py. */
object BrandGeometry {
    const val RING_R = 34f
    const val RING_W = 8f
    const val MICRO_START = 100f
    const val COSMIC_START = 280f
    const val ARC_SWEEP = 130f
    val TICK_ANGLES = floatArrayOf(120f, 140f, 160f, 180f, 200f)
    val TICK_LENGTHS = floatArrayOf(2.5f, 3.5f, 4.5f, 5.5f, 6.5f)
    const val TICK_OUTER = 27f
    const val TICK_W = 2.2f
    const val STAR_ARM = 17f
    const val STAR_INNER = 3.2f
    const val DOT_ANGLE = 75f
    const val DOT_R = 3.6f
}

object BrandMotion {
    const val LAUNCH_TOTAL_MS = 2200
    const val APERTURE_CONVERGE_MS = 900
    const val SCALE_TICKS_MS = 500
    const val STAR_IGNITE_MS = 600
    const val OPTICAL_SWEEP_MS = 1100
    const val SCREEN_TRANSITION_MS = 420
    const val PRESS_SCALE = 0.97f
}

/** Decides whether decorative motion runs. System preference always wins; the in-app switch can only reduce. */
object MotionPolicy {
    fun reduced(systemAnimatorScale: Float, inAppReduce: Boolean): Boolean =
        inAppReduce || !systemAnimatorScale.isFinite() || systemAnimatorScale <= 0f

    /** Screen transition length scaled by the system animator setting; 0 when motion is reduced. */
    fun transitionMs(systemAnimatorScale: Float, inAppReduce: Boolean): Int =
        if (reduced(systemAnimatorScale, inAppReduce)) 0
        else (BrandMotion.SCREEN_TRANSITION_MS * systemAnimatorScale.coerceIn(0.5f, 2f)).toInt()
}

/** Launch choreography as pure functions of elapsed time, shared by the Compose renderer and tests. */
data class LaunchFrame(val aperture: Float, val ticks: Float, val star: Float, val sweep: Float, val wordmark: Float)

object LaunchTimeline {
    private fun phase(t: Float, startMs: Int, lengthMs: Int): Float =
        ((t - startMs) / lengthMs).coerceIn(0f, 1f)

    private fun easeOutCubic(x: Float): Float { val i = 1f - x; return 1f - i * i * i }

    fun frame(elapsedMs: Float): LaunchFrame {
        val t = if (elapsedMs.isFinite()) elapsedMs.coerceIn(0f, BrandMotion.LAUNCH_TOTAL_MS.toFloat()) else 0f
        return LaunchFrame(
            aperture = easeOutCubic(phase(t, 0, BrandMotion.APERTURE_CONVERGE_MS)),
            ticks = easeOutCubic(phase(t, 450, BrandMotion.SCALE_TICKS_MS)),
            star = easeOutCubic(phase(t, 750, BrandMotion.STAR_IGNITE_MS)),
            sweep = phase(t, 900, BrandMotion.OPTICAL_SWEEP_MS),
            wordmark = easeOutCubic(phase(t, 1250, 650)),
        )
    }

    val complete: LaunchFrame get() = frame(BrandMotion.LAUNCH_TOTAL_MS.toFloat())
}
