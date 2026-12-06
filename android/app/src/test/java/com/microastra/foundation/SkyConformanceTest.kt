package com.microastra.foundation

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File

/** B25: runs shared/conformance/engine_sky.json and sky_logic.json, as iOS SkyTests does. */
class SkyConformanceTest {
    private val dir = File(System.getProperty("microastra.conformance.dir") ?: "../../shared/conformance")

    private fun load(name: String) = JSONObject(File(dir, name).readText())

    private fun JSONObject.objects(key: String) = getJSONArray(key).let { a -> (0 until a.length()).map { a.getJSONObject(it) } }

    private fun doubles(a: JSONArray) = DoubleArray(a.length()) { a.getDouble(it) }

    @Test fun engineSkyFixture() {
        assumeTrue("Host JNI library not configured", SkyBridge.available)
        val f = load("engine_sky.json")
        assertEquals(f.getInt("catalogue_size"), SkyBridge.catalogueSize)
        f.objects("bodies").forEach { c ->
            val r = SkyBridge.body(c.getInt("body"), c.getDouble("unix"), c.getDouble("latitude"), c.getDouble("longitude"))
            assertEquals(EngineBridge.OK, r.status)
            val b = r.body!!
            assertEquals(c.toString(), c.getDouble("azimuth"), b.azimuthDeg, 1e-9)
            assertEquals(c.toString(), c.getDouble("altitude"), b.altitudeDeg, 1e-9)
            assertEquals(c.toString(), c.getDouble("magnitude"), b.magnitude, 1e-9)
        }
        f.objects("identify").forEach { c ->
            val r = SkyBridge.identify(c.getDouble("unix"), c.getDouble("latitude"), c.getDouble("longitude"), c.getDouble("azimuth"), c.getDouble("altitude"), c.getDouble("radius"))
            assertEquals(EngineBridge.OK, r.status)
            assertEquals(c.toString(), c.getInt("expected_identified"), r.identified)
            assertEquals(c.toString(), c.getInt("expected_total"), r.total)
            assertEquals(c.getInt("expected_sun_warning") == 1, r.sunWarning)
            val first = c.optJSONArray("expected_first")
            if (first == null) assertEquals(0, r.candidates.size) else {
                assertEquals(first.getInt(0), r.candidates[0].kind)
                assertEquals(first.getInt(1), r.candidates[0].id)
            }
        }
        f.objects("names").forEach { assertEquals(it.getString("expected"), SkyBridge.starName(it.getInt("catalogue"))) }
        assertEquals(EngineBridge.INVALID_ARGUMENT, SkyBridge.body(9, 1.7e9, 0.0, 0.0).status)
        assertEquals(EngineBridge.INVALID_ARGUMENT, SkyBridge.identify(1.7e9, 0.0, 0.0, 0.0, 30.0, 0.5).status)
        assertNull(SkyBridge.starName(-1))
        val all = SkyBridge.objects(1765000000.0, 51.5, -0.13, 10.0, 3.0)
        assertEquals(EngineBridge.OK, all.status)
        assertEquals(all.total, all.objects.size)
    }

    @Test fun skyLogicFixture() {
        val f = load("sky_logic.json")
        f.objects("direction").forEach { assertEquals(it.toString(), it.getString("expected"), SkyText.direction(it.getDouble("azimuth"))) }
        f.objects("position").forEach { assertEquals(it.getString("expected"), SkyText.position(it.getDouble("azimuth"), it.getDouble("altitude"))) }
        f.objects("magnitude").forEach { assertEquals(it.getString("expected"), SkyText.magnitude(it.getDouble("value"))) }
        val m = f.getJSONObject("messages")
        m.getJSONObject("sun_warning").let { assertEquals(it.getString("expected"), SkyText.sunWarning(it.getDouble("separation"))) }
        m.getJSONObject("identified").let {
            assertEquals(it.getString("expected"), SkyText.identified(it.getString("name"), it.getDouble("magnitude"), it.getDouble("azimuth"), it.getDouble("altitude"), it.getDouble("radius")))
        }
        m.getJSONObject("ambiguous").let {
            val names = it.getJSONArray("names").let { a -> (0 until a.length()).map { i -> a.getString(i) } }
            assertEquals(it.getString("expected"), SkyText.ambiguous(names, it.getDouble("radius")))
        }
        m.getJSONObject("nothing").let { assertEquals(it.getString("expected"), SkyText.nothing(it.getDouble("radius"))) }
        f.objects("project").forEach { c ->
            val p = SkyMapProjection.project(c.getDouble("azimuth"), c.getDouble("altitude"))
            val e = c.optJSONArray("expected")
            if (e == null) assertNull(p) else { assertEquals(e.getDouble(0), p!!.first, 1e-9); assertEquals(e.getDouble(1), p.second, 1e-9) }
        }
        f.objects("dot").forEach { assertEquals(it.getDouble("expected"), SkyMapProjection.dot(it.getDouble("magnitude")), 1e-9) }
        f.objects("android_pointing").forEach { c ->
            val d = SkyPointing.fromAndroid(doubles(c.getJSONArray("matrix")), c.getDouble("declination"))!!
            val e = c.getJSONArray("expected")
            assertEquals(c.getString("name"), e.getDouble(0), d.azimuthDeg, 1e-6)
            assertEquals(c.getString("name"), e.getDouble(1), d.altitudeDeg, 1e-6)
        }
        f.objects("ios_pointing").forEach { c ->
            val d = SkyPointing.fromIos(doubles(c.getJSONArray("matrix")))!!
            val e = c.getJSONArray("expected")
            assertEquals(c.getString("name"), e.getDouble(0), d.azimuthDeg, 1e-6)
            assertEquals(c.getString("name"), e.getDouble(1), d.altitudeDeg, 1e-6)
        }
        f.objects("radius").forEach { c ->
            val r = SkyPointing.radius(c.getDouble("accuracy"))
            if (c.isNull("expected")) assertNull(r) else assertEquals(c.getDouble("expected"), r!!, 1e-12)
        }
        f.objects("android_accuracy").forEach { assertEquals(it.getDouble("expected"), SkyPointing.androidAccuracyDeg(it.getInt("status")), 0.0) }
        f.objects("parse").forEach { c ->
            val p = SkyLocation.parse(c.getString("text"))
            if (c.isNull("expected")) assertNull(c.toString(), p) else {
                val e = c.getJSONArray("expected")
                assertEquals(e.getDouble(0), p!!.latitudeDeg, 0.0)
                assertEquals(e.getDouble(1), p.longitudeDeg, 0.0)
                assertEquals(c.getString("text_expected"), p.text())
            }
        }
    }
}
