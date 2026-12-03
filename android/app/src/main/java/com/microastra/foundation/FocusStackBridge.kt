package com.microastra.foundation

/**
 * Kotlin binding to B21 focus stacking in the shared C++ engine (core/src/focus_stack.cpp).
 * Each output pixel is a captured value from the frame that is sharpest there; nothing is
 * synthesised. The index map is a relative focus order, not a calibrated depth.
 */
object FocusStackBridge {
    const val MAX_FRAMES = 16
    const val BORDER = 20
    const val MIN_SIZE = 96
    const val UNDETERMINED = 255

    private val loaded: Boolean = runCatching {
        val hostPath = System.getProperty("microastra.jni.path").orEmpty()
        if (hostPath.isNotEmpty()) System.load(hostPath) else System.loadLibrary("microastra_jni")
    }.isSuccess

    private external fun nativeFocusStack(frames: Array<ByteArray>, width: Int, height: Int, output: ByteArray, index: ByteArray): LongArray?

    val available: Boolean get() = loaded

    data class Result(
        val status: Int,
        val width: Int,
        val height: Int,
        val referenceFrame: Int,
        val unalignedMask: Int,
        val undeterminedPixels: Long,
        val shifts: List<Pair<Int, Int>>,
        val pixels: ByteArray?,
        val index: ByteArray?,
    ) {
        /** Fraction of pixels where no frame had enough detail to choose. */
        val undeterminedFraction: Double get() = if (width * height == 0) 0.0 else undeterminedPixels.toDouble() / (width * height)
    }

    fun stack(frames: List<ByteArray>, width: Int, height: Int): Result {
        val invalid = Result(EngineBridge.INVALID_ARGUMENT, 0, 0, 0, 0, 0, emptyList(), null, null)
        if (!loaded) return invalid.copy(status = EngineBridge.UNSUPPORTED)
        if (frames.size !in 2..MAX_FRAMES || width < MIN_SIZE || height < MIN_SIZE) return invalid
        val size = (width - 2 * BORDER) * (height - 2 * BORDER)
        val output = ByteArray(size)
        val index = ByteArray(size)
        val r = nativeFocusStack(frames.toTypedArray(), width, height, output, index) ?: return invalid
        val status = r[0].toInt()
        val shifts = frames.indices.map { r[6 + 2 * it].toInt() to r[7 + 2 * it].toInt() }
        return Result(status, r[1].toInt(), r[2].toInt(), r[3].toInt(), r[4].toInt(), r[5], shifts,
            if (status == EngineBridge.OK) output else null, if (status == EngineBridge.OK) index else null)
    }
}
