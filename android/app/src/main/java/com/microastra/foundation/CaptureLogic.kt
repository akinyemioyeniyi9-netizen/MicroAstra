package com.microastra.foundation

import java.security.MessageDigest
import java.util.Locale

/*
 * Pure capture-path logic shared in behaviour with ios/Sources/CaptureLogic.swift and checked by both apps against
 * shared/conformance/app_logic.json. No Android APIs here, so every rule runs in JVM unit tests.
 */

/**
 * Single photo; a burst aligned and stacked by the shared C++ engine (at most EngineBridge.MAX_FRAMES); or (B21,
 * Microscope only) a focus sweep merged by focus stacking.
 */
enum class CaptureMode(val frames: Int, val key: String, val label: String) {
    SINGLE(1, "single", "Single"),
    STACK(8, "stack", "Stack"),
    FOCUS(8, "focus", "Focus"),
    STARS(16, "stars", "Stars"),

    /** B26: lucky imaging of a planet or the Moon; the sharpest share of the burst is aligned and averaged. */
    LUCKY(24, "lucky", "Planet"),

    /** B24: microscope video; no frames go to the engine. */
    VIDEO(0, "video", "Video"),
    ;

    /** One line for the mode screen. */
    val detail: String get() = when (this) {
        SINGLE -> "One standard photo"
        STACK -> "$frames frames, aligned and stacked on device"
        FOCUS -> "$frames frames across a short focus sweep, merged for depth of field"
        STARS -> "$frames frames aligned on the stars (turn and shift) and stacked on device"
        LUCKY -> "$frames frames; the sharpest ${LuckyBridge.KEEP_PERCENT} % aligned and stacked on device"
        VIDEO -> "Up to ${VideoPolicy.MAX_SECONDS} s of video, no audio, kept as recorded"
    }

    /** Engine operation recorded in provenance. */
    val operation: String get() = when (this) {
        FOCUS -> "ma_focus_stack_gray8"
        STARS -> "ma_star_stack_gray8"
        LUCKY -> "ma_lucky_stack_gray8"
        VIDEO -> "none"
        else -> "ma_burst_stack_gray8"
    }

    companion object {
        /** Modes offered for [instrument]: focus stacking and video are for close subjects only. */
        fun available(instrument: Instrument): List<CaptureMode> =
            if (instrument == Instrument.Microscope) listOf(SINGLE, STACK, FOCUS, VIDEO) else listOf(SINGLE, STACK, LUCKY, STARS)
    }
}

/** A rear camera as the platform reports it. [closestFocusMetres] is null when the lens reports no focus range. */
data class LensInfo(val id: String, val focalLengthMm: Float, val closestFocusMetres: Float?)

object LensChoice {
    /**
     * Microscope: the lens that focuses closest (ties: shorter focal length, then id).
     * Telescope: the longest focal length (ties: closer focus, then id). Null when there is no rear lens.
     */
    fun choose(instrument: Instrument, lenses: List<LensInfo>): LensInfo? {
        val focus = { l: LensInfo -> l.closestFocusMetres ?: Float.POSITIVE_INFINITY }
        val order = when (instrument) {
            Instrument.Microscope -> compareBy<LensInfo>(focus, { it.focalLengthMm }, { it.id })
            Instrument.Telescope -> compareBy<LensInfo>({ -it.focalLengthMm }, focus, { it.id })
        }
        return lenses.minWithOrNull(order)
    }

    /** Camera2 reports LENS_INFO_MINIMUM_FOCUS_DISTANCE in diopters; 0 means fixed focus. */
    fun closestFocusFromDiopters(diopters: Float?): Float? = if (diopters == null || !(diopters > 0f)) null else 1f / diopters

    /** AVFoundation reports minimumFocusDistance in millimetres; negative means unknown. */
    fun closestFocusFromMillimetres(mm: Float?): Float? = if (mm == null || !(mm > 0f)) null else mm / 1000f

    fun describe(lens: LensInfo): String = String.format(Locale.ROOT, "Rear lens %.1f mm", lens.focalLengthMm)
}

/** Grey working copy for the engine: integer BT.601 luma, longest side at most [MAX_SIDE]. */
object Gray8 {
    const val MAX_SIDE = 1024

    fun luma(r: Int, g: Int, b: Int): Int = (77 * r + 150 * g + 29 * b + 128) shr 8

    fun fromArgb(pixels: IntArray): ByteArray = ByteArray(pixels.size) { i ->
        val p = pixels[i]
        luma((p shr 16) and 255, (p shr 8) and 255, p and 255).toByte()
    }

    /** Working size for a [width] x [height] image, or null when it is too small for burst stacking. */
    fun workingSize(width: Int, height: Int, maxSide: Int = MAX_SIDE): Pair<Int, Int>? {
        if (width <= 0 || height <= 0) return null
        val longest = maxOf(width, height)
        val (w, h) = if (longest <= maxSide) {
            width to height
        } else {
            val scale = maxSide.toDouble() / longest
            maxOf(1, Math.round(width * scale).toInt()) to maxOf(1, Math.round(height * scale).toInt())
        }
        return if (w < EngineBridge.BURST_MIN_SIZE || h < EngineBridge.BURST_MIN_SIZE) null else w to h
    }
}

/** When a live camera may start. The Telescope always needs the Sun safety confirmation for this session. */
object CameraStartGate {
    fun canStart(instrument: Instrument, sunConfirmed: Boolean, buildEnabled: Boolean, permissionGranted: Boolean, foreground: Boolean): Boolean =
        buildEnabled && permissionGranted && foreground && (instrument == Instrument.Microscope || sunConfirmed)

    /** The Sun safety sheet is shown before every Telescope camera session and never for the Microscope. */
    fun needsSunCheck(instrument: Instrument): Boolean = instrument == Instrument.Telescope
}

object StackSummary {
    fun largestShift(shifts: List<Pair<Int, Int>>): Double = shifts.maxOfOrNull { (dx, dy) -> Math.hypot(dx.toDouble(), dy.toDouble()) } ?: 0.0

    fun formatShift(px: Double): String = String.format(Locale.ROOT, "%.1f px", px)

    fun statusName(status: Int): String = when (status) {
        EngineBridge.OK -> "OK"
        EngineBridge.INVALID_ARGUMENT -> "INVALID_ARGUMENT"
        EngineBridge.UNSUPPORTED -> "UNSUPPORTED"
        EngineBridge.BUFFER_TOO_SMALL -> "BUFFER_TOO_SMALL"
        EngineBridge.CANCELLED -> "CANCELLED"
        6 -> "OUT_OF_MEMORY"
        EngineBridge.AMBIGUOUS -> "AMBIGUOUS"
        else -> "ERROR_$status"
    }
}

fun sha256Hex(bytes: ByteArray): String = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it.toInt() and 255) }

/** Inputs for the provenance record saved next to every result. */
data class ProvenanceInput(
    val instrument: Instrument,
    val createdMillis: Long,
    val platform: String,
    val mode: CaptureMode,
    val lens: String,
    val framesRequested: Int,
    val originals: List<Pair<Long, String>>,
    val engineAbi: Int?,
    val engineStatus: String?,
    val workingWidth: Int?,
    val workingHeight: Int?,
    val shifts: List<Pair<Int, Int>>?,
    val failedFrame: Int?,
    val resultWidth: Int?,
    val resultHeight: Int?,
    /** B20: optical geometry of the burst; null when the camera did not report it (and for synthetic previews). */
    val geometry: CaptureGeometry? = null,
    /** B26: which frames the lucky stack used; null for other modes. */
    val lucky: LuckyRecord? = null,
)

/** Deterministic JSON (fixed key order, integers and strings only) so Android and iOS write identical records. */
object Provenance {
    const val FORMAT = "microastra.result.v1"
    const val LIMITATIONS = "Translation-only alignment and mean stacking of a reduced grey working copy on this device. " +
        "Engineering output, not a measurement, calibration or resolution claim. Originals are unmodified."
    const val FOCUS_LIMITATIONS = "Focus stack of a reduced grey working copy on this device: each pixel is taken from the frame " +
        "that is sharpest there after translation-only alignment. Frames differ in focus and magnification, so no scale applies. " +
        "Engineering output, not a measurement or depth claim. Originals are unmodified."

    const val STAR_LIMITATIONS = "Star stack of a reduced grey working copy on this device: frames aligned by rotation and translation " +
        "from matched stars (no lens-distortion or field-rotation-centre model) and averaged; frames that did not match were left out. " +
        "shifts_px lists rounded translations only. Engineering output, not an astrometric, photometric or limiting-magnitude claim. " +
        "Originals are unmodified."

    const val LUCKY_LIMITATIONS = "Lucky stack of a reduced grey working copy on this device: frames ranked by a sharpness score, " +
        "the sharpest share aligned by whole-pixel translation to the sharpest frame and averaged; the rest were left out. " +
        "A phone burst is far slower than a planetary video camera, so this picks steadier moments rather than freezing the air. " +
        "No de-rotation, sub-pixel alignment or deconvolution. Noise values are estimates that include fine detail. " +
        "Engineering output, not a measurement. Originals are unmodified."

    fun limitationsText(mode: CaptureMode): String = when (mode) {
        CaptureMode.FOCUS -> FOCUS_LIMITATIONS
        CaptureMode.STARS -> STAR_LIMITATIONS
        CaptureMode.LUCKY -> LUCKY_LIMITATIONS
        else -> LIMITATIONS
    }

    private fun str(s: String): String = buildString {
        append('"')
        for (c in s) when {
            c == '"' -> append("\\\"")
            c == '\\' -> append("\\\\")
            c < ' ' -> append(String.format(Locale.ROOT, "\\u%04x", c.code))
            else -> append(c)
        }
        append('"')
    }

    private fun num(v: Int?): String = v?.toString() ?: "null"

    fun json(p: ProvenanceInput): String {
        val stacked = p.resultWidth != null && p.resultHeight != null
        val originals = p.originals.mapIndexed { i, (bytes, sha) -> "{\"file\":${str(originalName(i))},\"bytes\":$bytes,\"sha256\":${str(sha)}}" }
        val engine = if (p.engineStatus == null) "null" else
            "{\"abi\":${num(p.engineAbi)},\"operation\":${str(p.mode.operation)},\"status\":${str(p.engineStatus)}," +
                "\"working_width\":${num(p.workingWidth)},\"working_height\":${num(p.workingHeight)}}"
        val shifts = p.shifts?.joinToString(",", "[", "]") { (dx, dy) -> "[$dx,$dy]" } ?: "null"
        val result = if (stacked) "{\"file\":\"result.png\",\"width\":${p.resultWidth},\"height\":${p.resultHeight},\"pixel_format\":\"GRAY8\"}" else "null"
        return "{\"format\":${str(FORMAT)},\"instrument\":${str(p.instrument.name)},\"created_ms\":${p.createdMillis}," +
            "\"platform\":${str(p.platform)},\"capture_mode\":${str(p.mode.key)},\"lens\":${str(p.lens)}," +
            "\"frames_requested\":${p.framesRequested},\"frames_captured\":${p.originals.size},\"engine\":$engine," +
            "\"shifts_px\":$shifts,\"failed_frame\":${num(p.failedFrame)},\"result\":$result," +
            "\"originals\":${originals.joinToString(",", "[", "]")},\"limitations\":${str(limitationsText(p.mode))}" +
            (p.geometry?.let { ",\"geometry\":${it.json()}" } ?: "") + (p.lucky?.let { ",\"lucky\":${it.json()}" } ?: "") + "}"
    }

    fun originalName(index: Int): String = "frame_$index.jpg"
}
