package com.microastra.foundation

/**
 * Kotlin binding to B26 lucky imaging in the shared C++ engine (core/src/lucky.cpp): frames are ranked by sharpness,
 * the sharpest share is aligned by whole-pixel translation to the sharpest frame and averaged. Engineering output.
 */
object LuckyBridge {
    const val MAX_FRAMES = 32
    const val MIN_SIZE = 160
    const val MARGIN = 52
    /** Share of the burst kept: the sharpest quarter. */
    const val KEEP_PERCENT = 25

    private val loaded: Boolean = runCatching {
        val hostPath = System.getProperty("microastra.jni.path").orEmpty()
        if (hostPath.isNotEmpty()) System.load(hostPath) else System.loadLibrary("microastra_jni")
    }.isSuccess

    private external fun nativeLucky(frames: Array<ByteArray>, width: Int, height: Int, keepPercent: Int, output: ByteArray): DoubleArray?

    val available: Boolean get() = loaded

    data class Result(
        val status: Int,
        val width: Int,
        val height: Int,
        val referenceFrame: Int,
        val selectedMask: Int,
        val stackedMask: Int,
        val referenceNoise: Double,
        val stackNoise: Double,
        val sharpness: List<Double>,
        /** Frame i matches the reference at (x + dx, y + dy); (0, 0) for frames not stacked. */
        val shifts: List<Pair<Int, Int>>,
        val pixels: ByteArray?,
    ) {
        val selectedCount: Int get() = Integer.bitCount(selectedMask)
        val stackedCount: Int get() = Integer.bitCount(stackedMask)
        fun stacked(i: Int): Boolean = stackedMask and (1 shl i) != 0
        val framesUsed: List<Int> get() = sharpness.indices.filter(::stacked)
    }

    fun stack(frames: List<ByteArray>, width: Int, height: Int, keepPercent: Int = KEEP_PERCENT): Result {
        val invalid = Result(EngineBridge.INVALID_ARGUMENT, 0, 0, 0, 0, 0, 0.0, 0.0, emptyList(), emptyList(), null)
        if (!loaded) return invalid.copy(status = EngineBridge.UNSUPPORTED)
        if (frames.size !in 2..MAX_FRAMES || width < MIN_SIZE || height < MIN_SIZE || keepPercent !in 10..100 ||
            frames.any { it.size != width * height }) return invalid
        val output = ByteArray((width - 2 * MARGIN) * (height - 2 * MARGIN))
        val r = nativeLucky(frames.toTypedArray(), width, height, keepPercent, output) ?: return invalid
        val status = r[0].toInt()
        val n = frames.size
        val per = if (r.size >= 8 + 3 * n) frames.indices.map { i -> Triple(r[8 + 3 * i], r[9 + 3 * i].toInt(), r[10 + 3 * i].toInt()) } else emptyList()
        return Result(status, r[1].toInt(), r[2].toInt(), r[3].toInt(), r[4].toInt(), r[5].toInt(), r[6], r[7],
            per.map { it.first }, per.map { it.second to it.third }, if (status == EngineBridge.OK) output else null)
    }
}
