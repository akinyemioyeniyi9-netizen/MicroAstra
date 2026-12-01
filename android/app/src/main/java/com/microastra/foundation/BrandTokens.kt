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

/** Focal Eye mark geometry on a 100-unit grid; mirrors design/brand_geometry.py. */
object BrandGeometry {
    const val AXIS_Y = 50f
    const val CELL_X = 14f
    const val CELL_R = 5f
    const val CELL_W = 2f
    const val NUCLEUS_R = 2f
    const val LENS_X = 41f
    const val LENS_H = 26f
    const val LENS_T = 6.5f
    const val LENS_W = 2.4f
    const val LENS_FILL = 0.22f
    const val STAR_X = 85f
    const val STAR_ARM = 9f
    const val STAR_INNER = 2.2f
    const val RAY_W = 1.6f
    val RAY_OFFSETS = floatArrayOf(-22f, -10f, 0f, 10f, 22f)
    /** Radius of each lens face (the lens is the overlap of two equal circles). */
    const val LENS_RADIUS = (LENS_H * LENS_H + LENS_T * LENS_T) / (2f * LENS_T)
}

object BrandMotion {
    const val LAUNCH_TOTAL_MS = 2200
    const val CELL_MS = 400
    const val RAYS_MS = 500
    const val LENS_MS = 450
    const val FOCUS_MS = 650
    const val STAR_IGNITE_MS = 450
    const val SCREEN_TRANSITION_MS = 420
    const val PRESS_SCALE = 0.97f
}

/** Decides whether decorative motion runs, following the system "Remove animations" (animator scale 0) setting. */
object MotionPolicy {
    fun reduced(systemAnimatorScale: Float): Boolean =
        !systemAnimatorScale.isFinite() || systemAnimatorScale <= 0f

    /** Screen transition length scaled by the system animator setting; 0 when motion is reduced. */
    fun transitionMs(systemAnimatorScale: Float): Int =
        if (reduced(systemAnimatorScale)) 0
        else (BrandMotion.SCREEN_TRANSITION_MS * systemAnimatorScale.coerceIn(0.5f, 2f)).toInt()
}

/**
 * Launch choreography as pure functions of elapsed time, shared by the Compose renderer and tests.
 * The light travels in order: cell appears, rays reach the lens, the lens forms, rays focus, the star ignites.
 */
data class LaunchFrame(val cell: Float, val near: Float, val lens: Float, val far: Float, val star: Float, val wordmark: Float)

object LaunchTimeline {
    private fun phase(t: Float, startMs: Int, lengthMs: Int): Float =
        ((t - startMs) / lengthMs).coerceIn(0f, 1f)

    private fun easeOutCubic(x: Float): Float { val i = 1f - x; return 1f - i * i * i }

    fun frame(elapsedMs: Float): LaunchFrame {
        val t = if (elapsedMs.isFinite()) elapsedMs.coerceIn(0f, BrandMotion.LAUNCH_TOTAL_MS.toFloat()) else 0f
        return LaunchFrame(
            cell = easeOutCubic(phase(t, 0, BrandMotion.CELL_MS)),
            near = easeOutCubic(phase(t, 300, BrandMotion.RAYS_MS)),
            lens = easeOutCubic(phase(t, 550, BrandMotion.LENS_MS)),
            far = easeOutCubic(phase(t, 850, BrandMotion.FOCUS_MS)),
            star = easeOutCubic(phase(t, 1350, BrandMotion.STAR_IGNITE_MS)),
            wordmark = easeOutCubic(phase(t, 1550, 650)),
        )
    }

    val complete: LaunchFrame get() = frame(BrandMotion.LAUNCH_TOTAL_MS.toFloat())
}
