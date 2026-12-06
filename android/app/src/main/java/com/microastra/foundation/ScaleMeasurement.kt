package com.microastra.foundation

import java.util.Locale
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/**
 * B20 rules that decide whether a stored scale calibration may be applied to an image, and how
 * calibrated lengths and scale bars are written. Pure logic, shared with iOS through
 * shared/conformance/measurement_logic.json.
 *
 * A calibration measured from a known-pitch target applies only to images taken with the same
 * camera, zoom, focus distance and resolution (Mandate s5: "absolute specimen scale requires
 * calibration at the relevant focus and geometry; camera zoom alone is insufficient"). When any
 * of these differs or the focus distance was not reported, no scale or measurement is shown.
 */
object ScaleMeasurement {
    const val ZOOM_RELATIVE_TOLERANCE = 0.005
    const val FOCUS_ABSOLUTE_TOLERANCE_DIOPTERS = 0.05
    const val FOCUS_RELATIVE_TOLERANCE = 0.02

    /** Optical geometry an image was captured with. focusDiopters is null when the camera did not report it. */
    data class Geometry(val cameraId: String, val zoomRatio: Double, val focusDiopters: Double?, val width: Int, val height: Int)

    data class Calibration(
        val geometry: Geometry,
        val umPerPx: Double,
        val umPerPxU: Double,
        val targetPitchUm: Double,
        val graduations: Int,
        val createdEpochMs: Long,
    )

    enum class Applicability(val code: String, val message: String) {
        APPLIES("applies", "Calibrated at this camera, zoom, focus and resolution."),
        DIFFERENT_CAMERA("different_camera", "Calibrated with a different camera lens."),
        DIFFERENT_ZOOM("different_zoom", "Calibrated at a different zoom."),
        FOCUS_NOT_REPORTED("focus_not_reported", "This camera did not report its focus distance, so the scale cannot be confirmed."),
        DIFFERENT_FOCUS("different_focus", "Focus has changed since calibration."),
        DIFFERENT_RESOLUTION("different_resolution", "Calibrated at a different image size."),
    }

    fun applicability(calibration: Calibration, image: Geometry): Applicability {
        val c = calibration.geometry
        if (c.cameraId != image.cameraId) return Applicability.DIFFERENT_CAMERA
        if (abs(c.zoomRatio - image.zoomRatio) > ZOOM_RELATIVE_TOLERANCE * c.zoomRatio) return Applicability.DIFFERENT_ZOOM
        val cf = c.focusDiopters
        val f = image.focusDiopters
        if (cf == null || f == null) return Applicability.FOCUS_NOT_REPORTED
        if (abs(cf - f) > max(FOCUS_ABSOLUTE_TOLERANCE_DIOPTERS, FOCUS_RELATIVE_TOLERANCE * abs(cf))) return Applicability.DIFFERENT_FOCUS
        if (c.width != image.width || c.height != image.height) return Applicability.DIFFERENT_RESOLUTION
        return Applicability.APPLIES
    }

    /**
     * Focus distance of a burst for calibration purposes: the median of the per-frame values when every frame
     * reported one and they agree within the focus tolerance; otherwise null (focus not confirmed).
     */
    fun burstFocus(values: List<Double?>): Double? {
        if (values.isEmpty() || values.any { it == null || !it.isFinite() }) return null
        val sorted = values.map { it!! }.sorted()
        val n = sorted.size
        val median = if (n % 2 == 1) sorted[n / 2] else (sorted[n / 2 - 1] + sorted[n / 2]) / 2
        val tolerance = max(FOCUS_ABSOLUTE_TOLERANCE_DIOPTERS, FOCUS_RELATIVE_TOLERANCE * abs(median))
        return if (sorted.last() - sorted.first() <= tolerance) median else null
    }

    /** Rounds half away from zero to `decimals` places and prints with exactly that many digits. */
    fun fixed(value: Double, decimals: Int): String {
        val f = 10.0.pow(decimals)
        val rounded = floor(abs(value) * f + 0.5) / f
        return String.format(Locale.ROOT, "%.${decimals}f", if (value < 0) -rounded else rounded)
    }

    /**
     * Length with expanded uncertainty (k = 2), uncertainty to two significant figures and the
     * value to the same decimal place. Micrometres below 1000 um, millimetres from 1000 um.
     */
    fun formatLength(lengthUm: Double, standardUncertaintyUm: Double): String {
        val mm = lengthUm >= 1000.0
        val divisor = if (mm) 1000.0 else 1.0
        val unit = if (mm) "mm" else "µm"
        val value = lengthUm / divisor
        val expanded = 2 * standardUncertaintyUm / divisor
        if (expanded <= 0.0) return "${fixed(value, if (mm) 3 else 1)} $unit"
        val decimals = min(6, max(0, 1 - floor(log10(expanded)).toInt()))
        return "${fixed(value, decimals)} ± ${fixed(expanded, decimals)} $unit (k=2)"
    }

    /** Scale bar label: whole 1/2/5 x 10^k values in um below 1000 um, otherwise mm. */
    fun formatBar(lengthUm: Double): String {
        val mm = lengthUm >= 1000.0
        val text = fixed(if (mm) lengthUm / 1000.0 else lengthUm, 3).trimEnd('0').trimEnd('.')
        return "$text ${if (mm) "mm" else "µm"}"
    }
}

/**
 * B20: optical geometry a burst was captured with, as the camera reported it. [focus] has one entry per frame (null
 * when that frame did not report it) in [focusUnit]: "diopters" from Camera2 LENS_FOCUS_DISTANCE on Android, or
 * "lens_position_percent" (AVFoundation lensPosition x 100, 0 = nearest, 100 = farthest) on iOS, which reports no focus distance.
 * Calibrations bind by camera id, so the two units are never compared with each other. Provenance records integer
 * fixed-point values (zoom x1000, focus x10000, rounded half away from zero) so both apps write the same JSON.
 */
data class CaptureGeometry(
    val cameraId: String,
    val zoom: Float,
    val focus: List<Float?>,
    val nearestFocus: Float,
    val focusUnit: String = DIOPTERS,
    /** B23: field of view across the image's long side at zoom 1, degrees, as the platform reports it; null if unknown. */
    val fieldOfViewDeg: Double? = null,
) {
    /** Focus of the whole burst for calibration binding (see [ScaleMeasurement.burstFocus]). */
    val burstFocus: Double? get() = ScaleMeasurement.burstFocus(focus.map { it?.toDouble() })

    /** Geometry of an analysis image of [width] x [height] derived from this burst. */
    fun at(width: Int, height: Int) = ScaleMeasurement.Geometry(cameraId, zoom.toDouble(), burstFocus, width, height)

    fun json(): String {
        fun fx(v: Double, scale: Double): Long = (kotlin.math.floor(kotlin.math.abs(v) * scale + 0.5) * kotlin.math.sign(v)).toLong()
        fun safe(s: String) = s.filter { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it == '-' || it == '_' || it == '.' }
        val values = focus.joinToString(",", "[", "]") { it?.let { v -> fx(v.toDouble(), 10_000.0).toString() } ?: "null" }
        val burst = burstFocus?.let { fx(it, 10_000.0).toString() } ?: "null"
        return "{\"camera_id\":\"${safe(cameraId)}\",\"zoom_x1000\":${fx(zoom.toDouble(), 1000.0)},\"focus_unit\":\"${safe(focusUnit)}\"," +
            "\"focus_x10000\":$values,\"burst_focus_x10000\":$burst,\"nearest_focus_x10000\":${fx(nearestFocus.toDouble(), 10_000.0)}" +
            (fieldOfViewDeg?.let { ",\"field_of_view_deg_x10000\":${fx(it, 10_000.0)}" } ?: "") + "}"

    /** B23: pinhole intrinsics for an analysis image of [width] x [height] from this burst; null without a field of view. */
    fun intrinsics(width: Int, height: Int): Intrinsics.Pinhole? =
        fieldOfViewDeg?.let { Intrinsics.fromFieldOfView(it, width, height, zoom.toDouble()) }
    }

    companion object {
        const val DIOPTERS = "diopters"
        const val LENS_POSITION_PERCENT = "lens_position_percent"
    }
}

/**
 * Local store of scale calibrations (app-private storage, never uploaded). One JSON file; the
 * user can delete any calibration. Writes go through a temporary file and an atomic rename.
 */
class CalibrationStore(private val file: java.io.File) {
    fun load(): List<ScaleMeasurement.Calibration> = runCatching {
        if (!file.exists()) return emptyList()
        val array = org.json.JSONArray(file.readText())
        (0 until array.length()).map { i ->
            val o = array.getJSONObject(i)
            val g = o.getJSONObject("geometry")
            ScaleMeasurement.Calibration(
                ScaleMeasurement.Geometry(
                    g.getString("camera_id"),
                    g.getDouble("zoom"),
                    if (g.isNull("focus_diopters")) null else g.getDouble("focus_diopters"),
                    g.getInt("width"),
                    g.getInt("height"),
                ),
                o.getDouble("um_per_px"),
                o.getDouble("um_per_px_u"),
                o.getDouble("target_pitch_um"),
                o.getInt("graduations"),
                o.getLong("created_epoch_ms"),
            )
        }
    }.getOrDefault(emptyList())

    fun save(all: List<ScaleMeasurement.Calibration>) {
        val array = org.json.JSONArray()
        all.forEach { c ->
            val g = org.json.JSONObject()
                .put("camera_id", c.geometry.cameraId)
                .put("zoom", c.geometry.zoomRatio)
                .put("focus_diopters", c.geometry.focusDiopters ?: org.json.JSONObject.NULL)
                .put("width", c.geometry.width)
                .put("height", c.geometry.height)
            array.put(
                org.json.JSONObject()
                    .put("geometry", g)
                    .put("um_per_px", c.umPerPx)
                    .put("um_per_px_u", c.umPerPxU)
                    .put("target_pitch_um", c.targetPitchUm)
                    .put("graduations", c.graduations)
                    .put("created_epoch_ms", c.createdEpochMs),
            )
        }
        file.parentFile?.mkdirs()
        val tmp = java.io.File(file.path + ".tmp")
        tmp.writeText(array.toString())
        if (!tmp.renameTo(file)) {
            tmp.delete()
            error("Could not save calibrations")
        }
    }

    /** Adds a calibration, replacing any earlier one for exactly the same geometry. */
    fun add(c: ScaleMeasurement.Calibration) = save(load().filter { it.geometry != c.geometry } + c)

    fun delete(c: ScaleMeasurement.Calibration) = save(load().filter { it != c })

    /** Most recent calibration that applies to the image geometry, if any. */
    fun applicable(image: ScaleMeasurement.Geometry): ScaleMeasurement.Calibration? =
        load().filter { ScaleMeasurement.applicability(it, image) == ScaleMeasurement.Applicability.APPLIES }
            .maxByOrNull { it.createdEpochMs }
}
