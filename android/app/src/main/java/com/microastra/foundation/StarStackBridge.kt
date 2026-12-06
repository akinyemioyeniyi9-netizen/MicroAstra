package com.microastra.foundation

/**
 * Kotlin binding to B23 star alignment, stacking and angular separation in the shared C++ engine
 * (core/src/star_stack.cpp). Frames are aligned by rotation and translation from matched stars and averaged;
 * frames that do not match are left out. No optical, astrometric or limiting-magnitude claim.
 */
object StarStackBridge {
    const val MAX_FRAMES = 32
    const val MIN_SIZE = 64

    private val loaded: Boolean = runCatching {
        val hostPath = System.getProperty("microastra.jni.path").orEmpty()
        if (hostPath.isNotEmpty()) System.load(hostPath) else System.loadLibrary("microastra_jni")
    }.isSuccess

    private external fun nativeStarStack(frames: Array<ByteArray>, width: Int, height: Int, output: ByteArray): DoubleArray?

    private external fun nativeAngle(fx: Double, fy: Double, cx: Double, cy: Double, focalURel: Double, x0: Double, y0: Double, x1: Double, y1: Double, pointU: Double): DoubleArray?

    val available: Boolean get() = loaded

    /** Frame i to reference: x' = cos(a) x - sin(a) y + dx, y' = sin(a) x + cos(a) y + dy. */
    data class Transform(val angleDeg: Double, val dx: Double, val dy: Double, val matched: Int, val residualPx: Double)

    data class Result(
        val status: Int,
        val width: Int,
        val height: Int,
        val referenceFrame: Int,
        val alignedMask: Int,
        val starsReference: Int,
        val minCoverage: Int,
        val transforms: List<Transform>,
        val pixels: ByteArray?,
    ) {
        val alignedCount: Int get() = Integer.bitCount(alignedMask)
        fun aligned(i: Int): Boolean = alignedMask and (1 shl i) != 0
    }

    fun stack(frames: List<ByteArray>, width: Int, height: Int): Result {
        val invalid = Result(EngineBridge.INVALID_ARGUMENT, 0, 0, 0, 0, 0, 0, emptyList(), null)
        if (!loaded) return invalid.copy(status = EngineBridge.UNSUPPORTED)
        if (frames.size !in 2..MAX_FRAMES || width < MIN_SIZE || height < MIN_SIZE || frames.any { it.size != width * height }) return invalid
        val output = ByteArray(width * height)
        val r = nativeStarStack(frames.toTypedArray(), width, height, output) ?: return invalid
        val status = r[0].toInt()
        val transforms = if (r.size >= 7 + 5 * frames.size) frames.indices.map { i ->
            val b = 7 + 5 * i
            Transform(r[b], r[b + 1], r[b + 2], r[b + 3].toInt(), r[b + 4])
        } else emptyList()
        return Result(status, r[1].toInt(), r[2].toInt(), r[3].toInt(), r[4].toInt(), r[5].toInt(), r[6].toInt(), transforms,
            if (status == EngineBridge.OK) output else null)
    }

    data class Angle(val status: Int, val degrees: Double, val uncertaintyDegrees: Double)

    fun angle(k: Intrinsics.Pinhole, x0: Double, y0: Double, x1: Double, y1: Double, pointUPx: Double): Angle {
        if (!loaded) return Angle(EngineBridge.UNSUPPORTED, 0.0, 0.0)
        val r = nativeAngle(k.fx, k.fy, k.cx, k.cy, k.focalURel, x0, y0, x1, y1, pointUPx) ?: return Angle(EngineBridge.INVALID_ARGUMENT, 0.0, 0.0)
        return Angle(r[0].toInt(), r[1], r[2])
    }
}
