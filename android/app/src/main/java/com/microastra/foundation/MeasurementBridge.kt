package com.microastra.foundation

/**
 * Kotlin binding to the B20 measurement functions of the shared C++ engine
 * (core/src/measurement.cpp). Thin: argument shaping and result types only.
 * Synthetic-tested; physical measurement acceptance needs device evidence (Gate R7-03).
 */
object MeasurementBridge {
    // Same JNI library as EngineBridge; host JVM tests load a desktop build through this property.
    private val loaded: Boolean = runCatching {
        val hostPath = System.getProperty("microastra.jni.path").orEmpty()
        if (hostPath.isNotEmpty()) System.load(hostPath) else System.loadLibrary("microastra_jni")
    }.isSuccess

    private external fun nativeCalibrateScale(
        pixels: ByteArray,
        width: Int,
        height: Int,
        segment: DoubleArray,
        band: Int,
        pitchUm: Double,
        pitchUUm: Double,
    ): DoubleArray?

    private external fun nativeMeasureLength(
        umPerPx: Double,
        umPerPxU: Double,
        x0: Double,
        y0: Double,
        x1: Double,
        y1: Double,
        pointUPx: Double,
    ): DoubleArray?

    private external fun nativeScaleBar(umPerPx: Double, imageWidth: Int, fraction: Double): DoubleArray?

    val available: Boolean get() = loaded

    /** Engine result of imaging a known-pitch target. Standard uncertainties (k = 1). */
    data class Scale(
        val status: Int,
        val periodPx: Double,
        val periodUPx: Double,
        val umPerPx: Double,
        val umPerPxU: Double,
        val correlation: Double,
        val angleCorrectionDeg: Double,
        val residualRmsPx: Double,
        val graduations: Int,
    )

    data class Length(val status: Int, val lengthPx: Double, val lengthUm: Double, val lengthUUm: Double)

    data class ScaleBar(val status: Int, val lengthUm: Double, val lengthPx: Double)

    fun calibrate(
        pixels: ByteArray,
        width: Int,
        height: Int,
        segment: DoubleArray,
        pitchUm: Double,
        pitchUUm: Double,
        band: Int = 4,
    ): Scale {
        val failed = Scale(EngineBridge.INVALID_ARGUMENT, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0)
        if (!loaded) return failed.copy(status = EngineBridge.UNSUPPORTED)
        val r = nativeCalibrateScale(pixels, width, height, segment, band, pitchUm, pitchUUm) ?: return failed
        return Scale(r[0].toInt(), r[1], r[2], r[3], r[4], r[5], r[6], r[7], r[8].toInt())
    }

    fun measure(umPerPx: Double, umPerPxU: Double, x0: Double, y0: Double, x1: Double, y1: Double, pointUPx: Double): Length {
        if (!loaded) return Length(EngineBridge.UNSUPPORTED, 0.0, 0.0, 0.0)
        val r = nativeMeasureLength(umPerPx, umPerPxU, x0, y0, x1, y1, pointUPx)
            ?: return Length(EngineBridge.INVALID_ARGUMENT, 0.0, 0.0, 0.0)
        return Length(r[0].toInt(), r[1], r[2], r[3])
    }

    fun scaleBar(umPerPx: Double, imageWidth: Int, fraction: Double = 0.25): ScaleBar {
        if (!loaded) return ScaleBar(EngineBridge.UNSUPPORTED, 0.0, 0.0)
        val r = nativeScaleBar(umPerPx, imageWidth, fraction) ?: return ScaleBar(EngineBridge.INVALID_ARGUMENT, 0.0, 0.0)
        return ScaleBar(r[0].toInt(), r[1], r[2])
    }
}
