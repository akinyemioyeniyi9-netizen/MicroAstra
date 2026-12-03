package com.microastra.foundation

import kotlin.math.PI
import kotlin.math.sqrt

/**
 * Kotlin binding to B22 object counting in the shared C++ engine (core/src/counting.cpp), plus the
 * shared wording of a count (shared/conformance/counting_logic.json). Counting is of image regions;
 * it is not identification and carries no biological or medical claim.
 */
object CountingBridge {
    const val POLARITY_AUTO = 0
    const val POLARITY_DARK = 1
    const val POLARITY_BRIGHT = 2
    const val COUNTED = 1
    const val CLUMP = 2
    const val UNRESOLVED = 4
    const val EDGE = 8
    const val DEFAULT_MIN_AREA = 12

    private val loaded: Boolean = runCatching {
        val hostPath = System.getProperty("microastra.jni.path").orEmpty()
        if (hostPath.isNotEmpty()) System.load(hostPath) else System.loadLibrary("microastra_jni")
    }.isSuccess

    private external fun nativeCount(pixels: ByteArray, width: Int, height: Int, polarity: Int, minArea: Int, capacity: Int): DoubleArray?

    val available: Boolean get() = loaded

    data class Item(val cx: Double, val cy: Double, val areaPx: Int, val flags: Int)

    data class Count(
        val status: Int,
        val polarity: Int,
        val threshold: Int,
        val separability: Double,
        val counted: Int,
        val clumps: Int,
        val countLow: Int,
        val countHigh: Int,
        val unresolved: Int,
        val edge: Int,
        val medianAreaPx: Double,
        val objectsTotal: Int,
        val objects: List<Item>,
    )

    fun count(pixels: ByteArray, width: Int, height: Int, polarity: Int = POLARITY_AUTO, minAreaPx: Int = DEFAULT_MIN_AREA, capacity: Int = 4096): Count {
        val failed = Count(EngineBridge.INVALID_ARGUMENT, 0, 0, 0.0, 0, 0, 0, 0, 0, 0, 0.0, 0, emptyList())
        if (!loaded) return failed.copy(status = EngineBridge.UNSUPPORTED)
        val r = nativeCount(pixels, width, height, polarity, minAreaPx, capacity) ?: return failed
        val n = r[12].toInt()
        val items = (0 until n).map { i -> Item(r[13 + 4 * i], r[14 + 4 * i], r[15 + 4 * i].toInt(), r[16 + 4 * i].toInt()) }
        return Count(r[0].toInt(), r[1].toInt(), r[2].toInt(), r[3], r[4].toInt(), r[5].toInt(), r[6].toInt(), r[7].toInt(),
            r[8].toInt(), r[9].toInt(), r[10], r[11].toInt(), items)
    }

    /** Plain-language result. `umPerPx` only when a calibration applies to this image (ScaleMeasurement). */
    fun summary(status: Int, countLow: Int, countHigh: Int, clumps: Int, unresolved: Int, edge: Int, medianAreaPx: Double, umPerPx: Double?): String {
        if (status != EngineBridge.OK) {
            return "Not counted: the image does not separate objects from the background clearly enough, or most objects are too small to resolve."
        }
        val noun = if (countHigh == 1) "object" else "objects"
        val head = if (countLow == countHigh) "$countLow $noun" else "$countLow–$countHigh $noun"
        val notes = mutableListOf<String>()
        if (clumps > 0) notes += "$clumps may be touching objects"
        if (unresolved > 0) notes += "$unresolved too small to resolve, not counted"
        if (edge > 0) notes += "$edge at the edge, not counted"
        val size = umPerPx?.let { s -> "median diameter ${ScaleMeasurement.fixed(2 * sqrt(medianAreaPx / PI) * s, 1)} µm" }
        return listOfNotNull(head, size).joinToString(", ") + if (notes.isEmpty()) "" else " (${notes.joinToString("; ")})"
    }
}
