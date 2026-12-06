package com.microastra.foundation

/**
 * Kotlin binding to B25 sky positions and pointing identification in the shared C++ engine (core/src/sky.cpp).
 * Low-precision ephemerides for the Sun, Moon and planets and a 921-star catalogue, all offline. No astrometric claim.
 */
object SkyBridge {
    const val SUN = 0
    const val MOON = 1
    const val STAR = 9
    private const val FIELDS = 10

    private val loaded: Boolean = runCatching {
        val hostPath = System.getProperty("microastra.jni.path").orEmpty()
        if (hostPath.isNotEmpty()) System.load(hostPath) else System.loadLibrary("microastra_jni")
    }.isSuccess

    private external fun nativeBody(body: Int, unixSeconds: Double, lat: Double, lon: Double): DoubleArray?

    private external fun nativeObjects(unixSeconds: Double, lat: Double, lon: Double, minAltitude: Double, maxMagnitude: Double, capacity: Int): DoubleArray?

    private external fun nativeIdentify(unixSeconds: Double, lat: Double, lon: Double, azimuth: Double, altitude: Double, radius: Double, capacity: Int): DoubleArray?

    private external fun nativeCatalogueSize(): Int

    private external fun nativeStarName(index: Int): String?

    val available: Boolean get() = loaded

    data class SkyObject(
        val kind: Int,
        val id: Int,
        val catalogue: Int,
        val raDeg: Double,
        val decDeg: Double,
        val azimuthDeg: Double,
        val altitudeDeg: Double,
        val magnitude: Double,
        val distanceAu: Double,
        val separationDeg: Double,
    ) {
        /** Display name: the body name, or the catalogue star's name. */
        val name: String get() = if (kind == STAR) starName(catalogue) ?: "HIP $id" else SkyText.BODY_NAMES.getOrElse(kind) { "Object" }
    }

    private fun objectAt(r: DoubleArray, offset: Int) = SkyObject(
        r[offset].toInt(), r[offset + 1].toInt(), r[offset + 2].toInt(), r[offset + 3], r[offset + 4], r[offset + 5],
        r[offset + 6], r[offset + 7], r[offset + 8], r[offset + 9],
    )

    data class BodyResult(val status: Int, val body: SkyObject?)

    fun body(body: Int, unixSeconds: Double, latitudeDeg: Double, longitudeDeg: Double): BodyResult {
        if (!loaded) return BodyResult(EngineBridge.UNSUPPORTED, null)
        val r = nativeBody(body, unixSeconds, latitudeDeg, longitudeDeg) ?: return BodyResult(EngineBridge.INVALID_ARGUMENT, null)
        val status = r[0].toInt()
        return BodyResult(status, if (status == EngineBridge.OK && r.size >= 1 + FIELDS) objectAt(r, 1) else null)
    }

    data class ObjectsResult(val status: Int, val total: Int, val objects: List<SkyObject>)

    fun objects(unixSeconds: Double, latitudeDeg: Double, longitudeDeg: Double, minAltitudeDeg: Double, maxMagnitude: Double, capacity: Int = 1000): ObjectsResult {
        if (!loaded) return ObjectsResult(EngineBridge.UNSUPPORTED, 0, emptyList())
        val r = nativeObjects(unixSeconds, latitudeDeg, longitudeDeg, minAltitudeDeg, maxMagnitude, capacity)
            ?: return ObjectsResult(EngineBridge.INVALID_ARGUMENT, 0, emptyList())
        val written = r[2].toInt()
        return ObjectsResult(r[0].toInt(), r[1].toInt(), (0 until written).filter { 3 + (it + 1) * FIELDS <= r.size }.map { objectAt(r, 3 + it * FIELDS) })
    }

    data class Identification(
        val status: Int,
        val total: Int,
        val identified: Int,
        val sunWarning: Boolean,
        val sunSeparationDeg: Double,
        val candidates: List<SkyObject>,
    ) {
        val named: SkyObject? get() = candidates.getOrNull(identified)
    }

    fun identify(unixSeconds: Double, latitudeDeg: Double, longitudeDeg: Double, azimuthDeg: Double, altitudeDeg: Double, radiusDeg: Double, capacity: Int = 16): Identification {
        val none = Identification(EngineBridge.INVALID_ARGUMENT, 0, -1, false, 180.0, emptyList())
        if (!loaded) return none.copy(status = EngineBridge.UNSUPPORTED)
        val r = nativeIdentify(unixSeconds, latitudeDeg, longitudeDeg, azimuthDeg, altitudeDeg, radiusDeg, capacity) ?: return none
        val written = r[2].toInt()
        val candidates = (0 until written).filter { 6 + (it + 1) * FIELDS <= r.size }.map { objectAt(r, 6 + it * FIELDS) }
        return Identification(r[0].toInt(), r[1].toInt(), r[3].toInt(), r[4].toInt() == 1, r[5], candidates)
    }

    /** The message for an identification, in SkyText wording. */
    fun message(result: Identification, radiusDeg: Double): String {
        val named = result.named
        return when {
            result.sunWarning -> SkyText.sunWarning(result.sunSeparationDeg)
            named != null -> SkyText.identified(named.name, named.magnitude, named.azimuthDeg, named.altitudeDeg, radiusDeg)
            result.candidates.isNotEmpty() -> SkyText.ambiguous(result.candidates.map { it.name }, radiusDeg)
            else -> SkyText.nothing(radiusDeg)
        }
    }

    val catalogueSize: Int get() = if (loaded) nativeCatalogueSize() else 0

    private val names = HashMap<Int, String?>()

    @Synchronized fun starName(index: Int): String? = if (!loaded) null else names.getOrPut(index) { nativeStarName(index) }
}
