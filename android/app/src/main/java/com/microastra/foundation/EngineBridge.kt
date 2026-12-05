package com.microastra.foundation

/**
 * Kotlin binding to the shared C++ engine (core/). Thin by design: argument checks and
 * result types only; registration and stacking happen in C++ so Android and iOS run the
 * same code. Synthetic-tested only; outputs are engineering results, not measurements.
 */
object EngineBridge {
    /** Status codes from core/include/microastra.h. */
    const val OK = 0
    const val INVALID_ARGUMENT = 1
    const val UNSUPPORTED = 2
    const val BUFFER_TOO_SMALL = 4
    const val CANCELLED = 5
    const val AMBIGUOUS = 7
    const val MAX_RADIUS = 4
    const val MAX_FRAMES = 8

    /** Burst stack geometry from core/include/microastra.h (MA_BURST_BORDER, MA_BURST_MIN_SIZE). */
    const val BURST_BORDER = 20
    const val BURST_MIN_SIZE = 64

    // Host JVM tests load a desktop build of the same JNI library through this property.
    private val loaded: Boolean = runCatching {
        val hostPath = System.getProperty("microastra.jni.path").orEmpty()
        if (hostPath.isNotEmpty()) System.load(hostPath) else System.loadLibrary("microastra_jni")
    }.isSuccess

    private external fun abiVersion(): Int

    private external fun capabilityFlags(): Long

    private external fun nativeRegister(reference: ByteArray, moving: ByteArray, width: Int, height: Int, radius: Int): IntArray?

    private external fun nativeAlignedStack(frames: Array<ByteArray>, width: Int, height: Int, radius: Int, output: ByteArray): IntArray?

    private external fun nativeBurstStack(frames: Array<ByteArray>, width: Int, height: Int, output: ByteArray): IntArray?

    val available: Boolean get() = loaded

    fun flags(): Long = if (loaded) runCatching { capabilityFlags() }.getOrDefault(0L) else 0L

    fun version(): Int? = if (loaded) runCatching { abiVersion() }.getOrNull() else null

    /** Shift such that moving(x + dx, y + dy) best matches reference(x, y). */
    data class Registration(val status: Int, val dx: Int, val dy: Int)

    data class Stack(val status: Int, val width: Int, val height: Int, val shifts: List<Pair<Int, Int>>, val failedFrame: Int, val pixels: ByteArray?)

    fun register(reference: ByteArray, moving: ByteArray, width: Int, height: Int, radius: Int): Registration {
        if (!loaded) return Registration(UNSUPPORTED, 0, 0)
        val r = nativeRegister(reference, moving, width, height, radius) ?: return Registration(INVALID_ARGUMENT, 0, 0)
        return Registration(r[0], r[1], r[2])
    }

    fun alignedStack(frames: List<ByteArray>, width: Int, height: Int, radius: Int): Stack {
        val outWidth = width - 2 * radius
        val outHeight = height - 2 * radius
        if (!loaded) return Stack(UNSUPPORTED, 0, 0, emptyList(), 0, null)
        if (radius !in 1..MAX_RADIUS || outWidth <= 0 || outHeight <= 0 || frames.size !in 2..MAX_FRAMES) {
            return Stack(INVALID_ARGUMENT, 0, 0, emptyList(), 0, null)
        }
        val output = ByteArray(outWidth * outHeight)
        val r = nativeAlignedStack(frames.toTypedArray(), width, height, radius, output)
            ?: return Stack(INVALID_ARGUMENT, 0, 0, emptyList(), 0, null)
        val shifts = frames.indices.map { r[4 + 2 * it] to r[5 + 2 * it] }
        return Stack(r[0], r[1], r[2], shifts, r[3], if (r[0] == OK) output else null)
    }

    /** Result of the two-level burst stack; shifts are total shifts in input pixels. */
    data class Burst(
        val status: Int,
        val width: Int,
        val height: Int,
        val shifts: List<Pair<Int, Int>>,
        val failedFrame: Int,
        val coarseAmbiguousMask: Int,
        val pixels: ByteArray?,
    )

    fun burstStack(frames: List<ByteArray>, width: Int, height: Int): Burst {
        val invalid = Burst(INVALID_ARGUMENT, 0, 0, emptyList(), 0, 0, null)
        if (!loaded) return invalid.copy(status = UNSUPPORTED)
        if (frames.size !in 2..MAX_FRAMES || width < BURST_MIN_SIZE || height < BURST_MIN_SIZE) return invalid
        val output = ByteArray((width - 2 * BURST_BORDER) * (height - 2 * BURST_BORDER))
        val r = nativeBurstStack(frames.toTypedArray(), width, height, output) ?: return invalid
        val shifts = frames.indices.map { r[5 + 2 * it] to r[6 + 2 * it] }
        return Burst(r[0], r[1], r[2], shifts, r[3], r[4], if (r[0] == OK) output else null)
    }
}
