package com.microastra.foundation

import kotlin.math.PI
import kotlin.math.atan
import kotlin.math.floor
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.tan

/**
 * B23 rules shared with iOS through shared/conformance/star_logic.json: pinhole intrinsics from the field of view,
 * angle wording, and star-stack result wording. Pure logic; no optical or astrometric claim.
 *
 * Gate R9-05: angles need validated intrinsics and orientation. The intrinsics here come from what the platform
 * reports (Camera2 focal length and sensor size, or AVFoundation field of view), assume the image spans the sensor's
 * long side and no distortion, and carry an assumed 3 % focal uncertainty. They stay labelled unvalidated until a
 * device check against a known angle.
 */
object Intrinsics {
    const val ASSUMED_FOCAL_U_REL = 0.03

    data class Pinhole(val fx: Double, val fy: Double, val cx: Double, val cy: Double, val focalURel: Double)

    /** Field of view across the sensor's long side, degrees, from Camera2 focal length and physical sensor size. */
    fun fieldOfViewDeg(focalMm: Double, sensorLongMm: Double): Double? {
        if (!(focalMm > 0) || !(sensorLongMm > 0) || !focalMm.isFinite() || !sensorLongMm.isFinite()) return null
        return 2 * atan(sensorLongMm / (2 * focalMm)) * 180 / PI
    }

    /** Pinhole for a [width] x [height] image whose long side spans [fovLongDeg] at zoom 1, digitally zoomed by [zoom]. */
    fun fromFieldOfView(fovLongDeg: Double, width: Int, height: Int, zoom: Double): Pinhole? {
        if (!(fovLongDeg > 0 && fovLongDeg < 180) || width <= 0 || height <= 0 || !(zoom >= 1) || !zoom.isFinite()) return null
        val f = max(width, height) / 2.0 / tan(fovLongDeg * PI / 360) * zoom
        return Pinhole(f, f, (width - 1) / 2.0, (height - 1) / 2.0, ASSUMED_FOCAL_U_REL)
    }

    /** Angle with expanded uncertainty (k = 2): degrees from 1°, arcminutes from 1′, otherwise arcseconds. */
    fun formatAngle(degrees: Double, standardUncertaintyDeg: Double): String {
        val (scale, unit) = when {
            degrees >= 1 -> 1.0 to "°"
            degrees * 60 >= 1 -> 60.0 to "′"
            else -> 3600.0 to "″"
        }
        val value = degrees * scale
        val expanded = 2 * standardUncertaintyDeg * scale
        if (!(expanded > 0)) return "${ScaleMeasurement.fixed(value, 2)}$unit"
        val decimals = min(6, max(0, 1 - floor(log10(expanded)).toInt()))
        return "${ScaleMeasurement.fixed(value, decimals)} ± ${ScaleMeasurement.fixed(expanded, decimals)}$unit (k=2)"
    }
}

object StarSummary {
    fun message(status: Int, frames: Int, aligned: Int, starsReference: Int, width: Int, height: Int): String {
        if (status != EngineBridge.OK) {
            return "Fewer than two frames showed enough matching stars, so nothing was stacked. The originals are kept as captured."
        }
        val left = frames - aligned
        val leftOut = if (left > 0) " $left ${if (left == 1) "frame" else "frames"} did not match the reference and ${if (left == 1) "was" else "were"} left out." else ""
        return "Star-stacked $aligned of $frames frames on this device ($starsReference stars in the reference frame). Grey working copy, $width × $height px.$leftOut"
    }
}
