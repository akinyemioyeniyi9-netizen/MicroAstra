package com.microastra.foundation

import java.util.Locale

/**
 * B24 microscope video, shared with iOS through shared/conformance/video_logic.json (Gate R6-04: no audio,
 * bounded duration, storage reserve). The recording is the platform encoder's output, kept as recorded: no frame is
 * analysed, enhanced or measured.
 */
object VideoPlan {
    const val FRAME_RATE = 30
    const val MIN_BITS_PER_SECOND = 2_000_000L
    const val MAX_BITS_PER_SECOND = 20_000_000L

    /** Shortest recording worth starting; below this the storage reserve refuses the recording. */
    const val MIN_SECONDS = 5

    /** Target encoder bit rate: 0.1 bit per pixel per frame, clamped to 2–20 Mbit/s. 0 for an invalid size. */
    fun bitsPerSecond(width: Int, height: Int, frameRate: Int): Long {
        if (width <= 0 || height <= 0 || frameRate <= 0) return 0
        return (width.toLong() * height * frameRate / 10).coerceIn(MIN_BITS_PER_SECOND, MAX_BITS_PER_SECOND)
    }

    /** Largest size (by pixels, then width) that fits 1920 × 1080 in either orientation; null when none does. */
    fun choose(sizes: List<Pair<Int, Int>>): Pair<Int, Int>? =
        sizes.filter { (w, h) -> w > 0 && h > 0 && maxOf(w, h) <= 1920 && minOf(w, h) <= 1080 }
            .maxWithOrNull(compareBy<Pair<Int, Int>>({ it.first.toLong() * it.second }, { it.first }))

    /** Whether a recording can start: at least [MIN_SECONDS] fit in storage above the reserve. */
    fun canStart(allowedSeconds: Int): Boolean = allowedSeconds >= MIN_SECONDS
}

/** Why a recording ended; [key] is written to provenance. */
enum class VideoStop(val key: String) {
    USER("user"),
    TIME_LIMIT("time_limit"),
    STORAGE("storage"),
    INTERRUPTED("interrupted"),
}

object VideoSummary {
    const val FORMAT = "microastra.video.v1"
    const val LIMITATIONS = "Video as recorded by this device's encoder (H.264, lossy compression), with no audio track. " +
        "No frame is analysed, enhanced, stacked or measured, and zoom above 1x is a digital crop. Not a measurement or a diagnosis."

    /** m:ss, rounded down to whole seconds. */
    fun clock(millis: Long): String {
        val s = (millis.coerceAtLeast(0) / 1000).toInt()
        return String.format(Locale.ROOT, "%d:%02d", s / 60, s % 60)
    }

    /** Megabytes (10^6 bytes) with one decimal. */
    fun megabytes(bytes: Long): String = String.format(Locale.ROOT, "%.1f MB", bytes.coerceAtLeast(0) / 1_000_000.0)

    fun stopText(stop: VideoStop, allowedSeconds: Int): String = when (stop) {
        VideoStop.USER -> "Stopped by you."
        VideoStop.TIME_LIMIT -> "Stopped at the $allowedSeconds s limit."
        VideoStop.STORAGE -> "Stopped to keep 500 MB free on this device."
        VideoStop.INTERRUPTED -> "Recording was interrupted; the part recorded before that is kept."
    }

    fun message(durationMillis: Long, bytes: Long, width: Int, height: Int, stop: VideoStop, allowedSeconds: Int): String =
        "Recorded ${clock(durationMillis)} of video, $width × $height px, ${megabytes(bytes)}, no audio. ${stopText(stop, allowedSeconds)}"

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

    /** provenance.json for a saved recording. Values come from the saved file (duration, size) and the encoder settings. */
    fun provenance(
        instrument: Instrument,
        createdMillis: Long,
        platform: String,
        lens: String,
        fileName: String,
        durationMillis: Long,
        bytes: Long,
        width: Int,
        height: Int,
        bitsPerSecond: Long,
        allowedSeconds: Int,
        stop: VideoStop,
    ): String = "{\"format\":${str(FORMAT)},\"instrument\":${str(instrument.name)},\"created_ms\":$createdMillis," +
        "\"platform\":${str(platform)},\"capture_mode\":\"video\",\"lens\":${str(lens)},\"file\":${str(fileName)}," +
        "\"duration_ms\":$durationMillis,\"bytes\":$bytes,\"width\":$width,\"height\":$height," +
        "\"frame_rate_target\":${VideoPlan.FRAME_RATE},\"bits_per_second_budget\":$bitsPerSecond,\"audio\":false," +
        "\"max_seconds\":${VideoPolicy.MAX_SECONDS},\"allowed_seconds\":$allowedSeconds,\"stopped_by\":${str(stop.key)}," +
        "\"processing\":\"none\",\"limitations\":${str(LIMITATIONS)}}"
}
