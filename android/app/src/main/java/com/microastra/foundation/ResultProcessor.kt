package com.microastra.foundation

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream

/**
 * Turns a captured burst into a reviewable result: decodes each JPEG original to the grey working copy
 * ([Gray8.workingSize], EXIF rotation applied), runs the shared C++ burst stack, and encodes the stacked grey image
 * as PNG. Originals are never changed. Call off the main thread. Mirrors ios/Sources/ResultProcessor.swift.
 */
object ResultProcessor {
    data class Outcome(
        val instrument: Instrument,
        val mode: CaptureMode,
        val originals: List<ByteArray>,
        val display: Bitmap?,
        val resultPng: ByteArray?,
        val shifts: List<Pair<Int, Int>>?,
        val provenance: ProvenanceInput,
        /** Plain-language outcome for the result screen. */
        val message: String,
        /** B20: grey image the analysis tools work on (the stacked result, or the single photo's working copy). */
        val analysis: AnalysisImage? = null,
        /** B20: geometry of [analysis], for binding scale calibrations; null when the camera did not report it. */
        val geometry: ScaleMeasurement.Geometry? = null,
        /** B23: pinhole intrinsics of [analysis] from the reported field of view; null when unknown (no angles then). */
        val intrinsics: Intrinsics.Pinhole? = null,
        /** B23: per-frame star alignment, for the result screen. */
        val stars: StarStackBridge.Result? = null,
        /** B26: per-frame sharpness and selection of a lucky stack, for the result screen. */
        val lucky: LuckyBridge.Result? = null,
    ) {
        val stacked: Boolean get() = resultPng != null
    }

    private fun rotation(jpeg: ByteArray): Int = runCatching {
        when (ExifInterface(ByteArrayInputStream(jpeg)).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
            ExifInterface.ORIENTATION_ROTATE_90 -> 90
            ExifInterface.ORIENTATION_ROTATE_180 -> 180
            ExifInterface.ORIENTATION_ROTATE_270 -> 270
            else -> 0
        }
    }.getOrDefault(0)

    /** Decodes [jpeg] upright with its longest side at most [maxSide]; null when it cannot be decoded. */
    fun decodeUpright(jpeg: ByteArray, maxSide: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= maxSide) sample *= 2
        val decoded = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size, BitmapFactory.Options().apply { inSampleSize = sample }) ?: return null
        val degrees = rotation(jpeg)
        val upright = if (degrees == 0) decoded else Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, Matrix().apply { postRotate(degrees.toFloat()) }, true)
        val size = Gray8.workingSize(upright.width, upright.height, maxSide) ?: return upright
        return if (size.first == upright.width && size.second == upright.height) upright else Bitmap.createScaledBitmap(upright, size.first, size.second, true)
    }

    private fun gray(bitmap: Bitmap): ByteArray {
        val pixels = IntArray(bitmap.width * bitmap.height)
        bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
        return Gray8.fromArgb(pixels)
    }

    private fun grayBitmap(pixels: ByteArray, width: Int, height: Int): Bitmap {
        val argb = IntArray(pixels.size) { i -> val v = pixels[i].toInt() and 255; (0xff shl 24) or (v shl 16) or (v shl 8) or v }
        return Bitmap.createBitmap(argb, width, height, Bitmap.Config.ARGB_8888)
    }

    fun process(
        instrument: Instrument,
        mode: CaptureMode,
        lens: String,
        frames: List<ByteArray>,
        now: Long,
        capture: CaptureGeometry? = null,
        progress: (String) -> Unit = {},
    ): Outcome {
        val originals = frames.map { it.size.toLong() to sha256Hex(it) }
        fun provenance(status: String?, w: Int?, h: Int?, shifts: List<Pair<Int, Int>>?, failed: Int?, rw: Int?, rh: Int?) = ProvenanceInput(
            instrument, now, "android", mode, lens, mode.frames, originals, if (status == null) null else EngineBridge.version(), status, w, h, shifts, failed, rw, rh, capture,
        )
        if (frames.size < 2) {
            progress("Preparing photo")
            val display = frames.firstOrNull()?.let { decodeUpright(it, 2048) }
            val working = frames.firstOrNull()?.let { decodeUpright(it, Gray8.MAX_SIDE) }
            val analysis = working?.let { AnalysisImage(gray(it), it.width, it.height) }
            return Outcome(instrument, mode, frames, display, null, null, provenance(null, null, null, null, null, null, null),
                if (display == null) "The photo could not be displayed, but the original is kept as captured." else "Single photo. Nothing was stacked.",
                analysis, analysis?.let { a -> capture?.at(a.width, a.height) }, analysis?.let { a -> capture?.intrinsics(a.width, a.height) })
        }
        if (mode == CaptureMode.LUCKY) return lucky(instrument, mode, frames, capture, ::provenance, progress)
        val working = frames.mapIndexed { i, jpeg ->
            progress("Preparing frame ${i + 1} of ${frames.size}")
            decodeUpright(jpeg, Gray8.MAX_SIDE)
        }
        val first = working.firstOrNull()
        val sameSize = first != null && working.all { it != null && it.width == first.width && it.height == first.height }
        val display = first?.let { decodeUpright(frames.first(), 2048) }
        if (!sameSize || first == null || first.width < EngineBridge.BURST_MIN_SIZE || first.height < EngineBridge.BURST_MIN_SIZE) {
            return Outcome(instrument, mode, frames, display, null, null, provenance("DECODE_FAILED", first?.width, first?.height, null, null, null, null),
                "The frames could not be prepared for stacking. The originals are kept as captured.")
        }
        if (mode == CaptureMode.STARS) return stars(instrument, mode, frames, display, working.map { gray(it!!) }, first.width, first.height, capture, ::provenance, progress)
        if (mode == CaptureMode.FOCUS) return focus(instrument, mode, frames, display, working.map { gray(it!!) }, first.width, first.height, capture, ::provenance, progress)
        progress("Aligning and stacking on device")
        val burst = EngineBridge.burstStack(working.map { gray(it!!) }, first.width, first.height)
        val status = StackSummary.statusName(burst.status)
        if (burst.status != EngineBridge.OK || burst.pixels == null) {
            val message = if (burst.status == EngineBridge.AMBIGUOUS) {
                "Frame ${burst.failedFrame + 1} could not be aligned with confidence (too little detail, or the phone moved more than 20 px), so nothing was stacked. The originals are kept as captured."
            } else {
                "The engine did not stack these frames ($status). The originals are kept as captured."
            }
            return Outcome(instrument, mode, frames, display, null, null,
                provenance(status, first.width, first.height, null, if (burst.status == EngineBridge.AMBIGUOUS) burst.failedFrame else null, null, null), message)
        }
        val result = grayBitmap(burst.pixels, burst.width, burst.height)
        val png = ByteArrayOutputStream().use { out -> check(result.compress(Bitmap.CompressFormat.PNG, 100, out)); out.toByteArray() }
        return Outcome(instrument, mode, frames, result, png, burst.shifts,
            provenance(status, first.width, first.height, burst.shifts, null, burst.width, burst.height),
            "Stacked ${frames.size} frames on this device. Grey working copy, ${burst.width} × ${burst.height} px.",
            AnalysisImage(burst.pixels, burst.width, burst.height), capture?.at(burst.width, burst.height), capture?.intrinsics(burst.width, burst.height))
    }

    /** B23: star alignment (rotation + translation) and mean stack. Same focus and zoom throughout, so geometry applies. */
    private fun stars(
        instrument: Instrument, mode: CaptureMode, frames: List<ByteArray>, display: Bitmap?, grays: List<ByteArray>, width: Int, height: Int,
        capture: CaptureGeometry?, provenance: (String?, Int?, Int?, List<Pair<Int, Int>>?, Int?, Int?, Int?) -> ProvenanceInput, progress: (String) -> Unit,
    ): Outcome {
        progress("Finding stars and aligning on device")
        val r = StarStackBridge.stack(grays, width, height)
        val status = StackSummary.statusName(r.status)
        val message = StarSummary.message(r.status, frames.size, r.alignedCount, r.starsReference, r.width, r.height)
        val pixels = r.pixels
        if (r.status != EngineBridge.OK || pixels == null) {
            return Outcome(instrument, mode, frames, display, null, null, provenance(status, width, height, null, null, null, null), message, stars = r)
        }
        val shifts = r.transforms.map { kotlin.math.round(it.dx).toInt() to kotlin.math.round(it.dy).toInt() }
        val result = grayBitmap(pixels, r.width, r.height)
        val png = ByteArrayOutputStream().use { out -> check(result.compress(Bitmap.CompressFormat.PNG, 100, out)); out.toByteArray() }
        return Outcome(instrument, mode, frames, result, png, shifts, provenance(status, width, height, shifts, null, r.width, r.height), message,
            AnalysisImage(pixels, r.width, r.height), capture?.at(r.width, r.height), capture?.intrinsics(r.width, r.height), r)
    }

    /**
     * B26: lucky stack. Each frame is reduced to grey as it is decoded so a long burst never holds every bitmap at
     * once. Same focus and zoom throughout, so geometry applies.
     */
    private fun lucky(
        instrument: Instrument, mode: CaptureMode, frames: List<ByteArray>, capture: CaptureGeometry?,
        provenance: (String?, Int?, Int?, List<Pair<Int, Int>>?, Int?, Int?, Int?) -> ProvenanceInput, progress: (String) -> Unit,
    ): Outcome {
        val grays = ArrayList<ByteArray>(frames.size)
        var width = 0
        var height = 0
        var same = true
        frames.forEachIndexed { i, jpeg ->
            progress("Preparing frame ${i + 1} of ${frames.size}")
            val b = decodeUpright(jpeg, Gray8.MAX_SIDE)
            if (b == null || (i > 0 && (b.width != width || b.height != height))) {
                same = false
            } else {
                width = b.width
                height = b.height
                grays.add(gray(b))
                b.recycle()
            }
        }
        val display = frames.firstOrNull()?.let { decodeUpright(it, 2048) }
        if (!same || grays.size != frames.size || width < LuckyBridge.MIN_SIZE || height < LuckyBridge.MIN_SIZE) {
            return Outcome(instrument, mode, frames, display, null, null, provenance("DECODE_FAILED", width.takeIf { it > 0 }, height.takeIf { it > 0 }, null, null, null, null),
                "The frames could not be prepared for stacking. The originals are kept as captured.")
        }
        progress("Choosing the sharpest frames and stacking on device")
        val r = LuckyBridge.stack(grays, width, height)
        val status = StackSummary.statusName(r.status)
        val message = LuckySummary.message(r.status, frames.size, r.selectedCount, r.stackedCount, r.referenceFrame, r.referenceNoise, r.stackNoise, r.width, r.height)
        val pixels = r.pixels
        if (r.status != EngineBridge.OK || pixels == null) {
            return Outcome(instrument, mode, frames, display, null, null, provenance(status, width, height, null, null, null, null), message, lucky = r)
        }
        val record = LuckyRecord(LuckyBridge.KEEP_PERCENT, r.referenceFrame, r.framesUsed, r.referenceNoise, r.stackNoise)
        val result = grayBitmap(pixels, r.width, r.height)
        val png = ByteArrayOutputStream().use { out -> check(result.compress(Bitmap.CompressFormat.PNG, 100, out)); out.toByteArray() }
        return Outcome(instrument, mode, frames, result, png, r.shifts,
            provenance(status, width, height, r.shifts, null, r.width, r.height).copy(lucky = record), message,
            AnalysisImage(pixels, r.width, r.height), capture?.at(r.width, r.height), capture?.intrinsics(r.width, r.height), lucky = r)
    }

    /** B21: focus stack of a sweep. Frames differ in focus and magnification, so the result carries no scale geometry. */
    private fun focus(
        instrument: Instrument, mode: CaptureMode, frames: List<ByteArray>, display: Bitmap?, grays: List<ByteArray>, width: Int, height: Int,
        capture: CaptureGeometry?, provenance: (String?, Int?, Int?, List<Pair<Int, Int>>?, Int?, Int?, Int?) -> ProvenanceInput, progress: (String) -> Unit,
    ): Outcome {
        progress("Aligning and focus stacking on device")
        val stack = FocusStackBridge.stack(grays, width, height)
        val status = StackSummary.statusName(stack.status)
        val pixels = stack.pixels
        if (stack.status != EngineBridge.OK || pixels == null) {
            val message = if (stack.status == EngineBridge.AMBIGUOUS) {
                "The frames could not be aligned with confidence (too little detail, or the phone moved), so nothing was merged. The originals are kept as captured."
            } else {
                "The engine did not focus stack these frames ($status). The originals are kept as captured."
            }
            return Outcome(instrument, mode, frames, display, null, null, provenance(status, width, height, null, null, null, null), message)
        }
        val result = grayBitmap(pixels, stack.width, stack.height)
        val png = ByteArrayOutputStream().use { out -> check(result.compress(Bitmap.CompressFormat.PNG, 100, out)); out.toByteArray() }
        val used = FocusSummary.framesUsed(stack.index ?: ByteArray(0), frames.size)
        return Outcome(instrument, mode, frames, result, png, stack.shifts,
            provenance(status, width, height, stack.shifts, null, stack.width, stack.height),
            FocusSummary.message(frames.size, used, stack.undeterminedFraction, stack.width, stack.height),
            AnalysisImage(pixels, stack.width, stack.height), null)
    }
}

/** B20: a tightly packed GRAY8 image for the analysis tools (calibrate, measure, count). */
class AnalysisImage(val pixels: ByteArray, val width: Int, val height: Int)
