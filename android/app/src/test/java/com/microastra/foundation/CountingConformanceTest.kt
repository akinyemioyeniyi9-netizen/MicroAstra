package com.microastra.foundation

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.security.MessageDigest
import java.util.Locale

/** B22: runs shared/conformance/engine_counting.json and counting_logic.json, as iOS CountingTests does. */
class CountingConformanceTest {
    private val dir = File(System.getProperty("microastra.conformance.dir") ?: "../../shared/conformance")

    private fun load(name: String) = JSONObject(File(dir, name).readText())

    private fun JSONObject.objects(key: String) = getJSONArray(key).let { a -> (0 until a.length()).map { a.getJSONObject(it) } }

    private fun sha(s: String) = MessageDigest.getInstance("SHA-256").digest(s.toByteArray()).joinToString("") { "%02x".format(it) }

    @Test fun engineCountingFixture() {
        assumeTrue("Host JNI library not configured", CountingBridge.available)
        val f = load("engine_counting.json")
        val codes = f.getJSONObject("status_codes")
        f.objects("cases").forEach { c ->
            val pixels = c.getString("pixels_hex").chunked(2).map { it.toInt(16).toByte() }.toByteArray()
            val r = CountingBridge.count(pixels, c.getInt("width"), c.getInt("height"), c.getInt("polarity"), c.getInt("min_area_px"))
            val name = c.getString("name")
            assertEquals(name, codes.getInt(c.getString("expected_status")), r.status)
            assertEquals(name, c.getInt("expected_counted"), r.counted)
            assertEquals(name, c.getInt("expected_count_low"), r.countLow)
            assertEquals(name, c.getInt("expected_count_high"), r.countHigh)
            assertEquals(name, c.getInt("expected_unresolved"), r.unresolved)
            assertEquals(name, c.getInt("expected_edge"), r.edge)
            assertEquals(name, c.getInt("expected_objects_total"), r.objectsTotal)
            val joined = r.objects.joinToString(";") { String.format(Locale.ROOT, "%.6f,%.6f,%d,%d", it.cx, it.cy, it.areaPx, it.flags) }
            assertEquals(name, c.getString("expected_objects_sha256"), sha(joined))
        }
        assertEquals(EngineBridge.INVALID_ARGUMENT, CountingBridge.count(ByteArray(4), 2, 2, minAreaPx = 0).status)
    }

    @Test fun summaryWording() {
        load("counting_logic.json").objects("summary").forEach {
            val um = if (it.isNull("um")) null else it.getDouble("um")
            assertEquals(
                it.getString("expected"),
                CountingBridge.summary(it.getInt("status"), it.getInt("low"), it.getInt("high"), it.getInt("clumps"), it.getInt("unresolved"), it.getInt("edge"), it.getDouble("median"), um),
            )
        }
    }
}
