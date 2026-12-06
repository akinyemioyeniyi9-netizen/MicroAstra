package com.microastra.foundation

import java.util.Locale
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * B25 sky map and pointing wording and geometry, shared with iOS through shared/conformance/sky_logic.json.
 * Positions come from the engine (SkyBridge); this file only formats, projects and converts sensor attitude.
 */
object SkyText {
    val BODY_NAMES = listOf("Sun", "Moon", "Mercury", "Venus", "Mars", "Jupiter", "Saturn", "Uranus", "Neptune")
    private val POINTS = listOf("N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW")

    /** 16-point compass direction of an azimuth (degrees from north through east). */
    fun direction(azimuthDeg: Double): String = POINTS[(((azimuthDeg % 360 + 360) % 360) / 22.5).roundToInt() % 16]

    fun position(azimuthDeg: Double, altitudeDeg: Double): String =
        if (altitudeDeg < 0) "below the horizon, ${direction(azimuthDeg)}"
        else "${altitudeDeg.roundToInt()}° up, ${direction(azimuthDeg)} (${((azimuthDeg % 360 + 360) % 360).roundToInt() % 360}°)"

    fun magnitude(m: Double): String = String.format(Locale.ROOT, "mag %.1f", m)

    fun sunWarning(separationDeg: Double): String =
        "The Sun is up, about ${separationDeg.roundToInt()}° from where the phone points. Turn away from the Sun. Nothing is identified near it."

    fun identified(name: String, magnitude: Double, azimuthDeg: Double, altitudeDeg: Double, radiusDeg: Double): String =
        "Brightest catalogued object within ${radiusDeg.roundToInt()}° of where the phone points: $name (${magnitude(magnitude)}, " +
            "${position(azimuthDeg, altitudeDeg)}). The phone's compass can be off by that much, so check by eye."

    fun ambiguous(names: List<String>, radiusDeg: Double): String =
        "Several objects of similar brightness within ${radiusDeg.roundToInt()}°: ${names.take(4).joinToString(", ")}. Not identified."

    fun nothing(radiusDeg: Double): String =
        "No catalogued object brighter than magnitude 4.5 within ${radiusDeg.roundToInt()}° of where the phone points."

    const val COMPASS_UNRELIABLE = "The compass is not reliable right now. Move the phone in a figure of eight away from metal, then try again."

    const val LIMITATIONS = "Positions are computed on this phone from built-in tables (Sun, Moon, planets and 921 stars to magnitude 4.5), " +
        "accurate to about 0.4° for the Moon and 0.2° or better for the rest; altitude has no allowance for atmospheric refraction. " +
        "Identification uses the phone's compass and tilt sensors, which are often several degrees off. Never point at the Sun."
}

/** Polar sky map: zenith at the centre, horizon on the unit circle, north up and east to the left (as seen looking up). */
object SkyMapProjection {
    /** (x, y) in the unit disc, y downwards; null below the horizon. */
    fun project(azimuthDeg: Double, altitudeDeg: Double): Pair<Double, Double>? {
        if (altitudeDeg < 0) return null
        val r = (90 - altitudeDeg.coerceAtMost(90.0)) / 90
        val a = azimuthDeg * PI / 180
        return round6(-r * sin(a)) to round6(-r * cos(a))
    }

    /** Dot radius (fraction of the map radius) for a magnitude: brighter is larger, clamped. */
    fun dot(magnitude: Double): Double = round6((0.022 - 0.0035 * magnitude).coerceIn(0.006, 0.03))

    private fun round6(v: Double) = (v * 1e6).roundToInt() / 1e6 + 0.0
}

/** Where the back camera points, from the platform's attitude, and how far that can be trusted. */
object SkyPointing {
    data class Direction(val azimuthDeg: Double, val altitudeDeg: Double)

    /**
     * Android: [r] is SensorManager.getRotationMatrixFromVector (row-major, device to world, world x east, y north,
     * z up). The back camera looks along device -z. [declinationDeg] (east positive) turns magnetic into true north.
     */
    fun fromAndroid(r: DoubleArray, declinationDeg: Double): Direction? {
        if (r.size < 9) return null
        return direction(-r[2], -r[5], -r[8], declinationDeg)
    }

    /**
     * iOS: [m] is CMAttitude.rotationMatrix (row-major m11..m33) in the xTrueNorthZVertical frame (x true north,
     * y west, z up), read as reference to device, so the camera direction -z is -(m31, m32, m33).
     */
    fun fromIos(m: DoubleArray): Direction? {
        if (m.size < 9) return null
        return direction(m[7], -m[6], -m[8], 0.0) // east = -west = m32
    }

    private fun direction(east: Double, north: Double, up: Double, declinationDeg: Double): Direction? {
        val n = hypot(hypot(east, north), up)
        if (!(n > 1e-9)) return null
        // Straight up or down the azimuth is undefined; report north.
        val az = if (hypot(east, north) < 1e-9 * n) 0.0 else ((atan2(east, north) * 180 / PI + declinationDeg) % 360 + 360) % 360
        val alt = asin((up / n).coerceIn(-1.0, 1.0)) * 180 / PI
        return Direction(round6(az), round6(alt))
    }

    /** Search radius for a heading accuracy in degrees: accuracy + 5, at least 8; null (do not identify) when unknown or above 30. */
    fun radius(headingAccuracyDeg: Double): Double? =
        if (!(headingAccuracyDeg >= 0) || headingAccuracyDeg > 30) null else max(8.0, headingAccuracyDeg + 5)

    /** Android SensorManager accuracy status (3 high, 2 medium, 1 low, 0 unreliable) as degrees, -1 when unreliable. */
    fun androidAccuracyDeg(status: Int): Double = when (status) { 3 -> 5.0; 2 -> 10.0; 1 -> 20.0; else -> -1.0 }

    private fun round6(v: Double) = (v * 1e6).roundToInt() / 1e6 + 0.0
}

/** Observer location typed by the person or read once from coarse location, kept to 0.1° (about 11 km). */
object SkyLocation {
    data class Place(val latitudeDeg: Double, val longitudeDeg: Double) {
        fun text(): String = String.format(Locale.ROOT, "%.1f°%s, %.1f°%s", abs(latitudeDeg), if (latitudeDeg >= 0) "N" else "S",
            abs(longitudeDeg), if (longitudeDeg >= 0) "E" else "W")

        fun stored(): String = String.format(Locale.ROOT, "%.1f,%.1f", latitudeDeg, longitudeDeg)
    }

    /** Rounds to 0.1° and validates; null when out of range. */
    fun place(latitudeDeg: Double, longitudeDeg: Double): Place? {
        if (!latitudeDeg.isFinite() || !longitudeDeg.isFinite() || abs(latitudeDeg) > 90 || abs(longitudeDeg) > 180) return null
        return Place((latitudeDeg * 10).roundToInt() / 10.0 + 0.0, (longitudeDeg * 10).roundToInt() / 10.0 + 0.0)
    }

    /** "51.5, -0.1" or "51.5 -0.1" (decimal degrees, north and east positive); null when not two valid numbers. */
    fun parse(text: String): Place? {
        val parts = text.trim().split(Regex("[,;\\s]+")).filter { it.isNotEmpty() }
        if (parts.size != 2) return null
        val lat = parts[0].toDoubleOrNull() ?: return null
        val lon = parts[1].toDoubleOrNull() ?: return null
        return place(lat, lon)
    }
}

