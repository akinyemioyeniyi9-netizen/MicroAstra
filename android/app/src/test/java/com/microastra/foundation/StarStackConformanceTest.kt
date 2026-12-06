package com.microastra.foundation

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.security.MessageDigest

/** B23: runs shared/conformance/engine_star_stack.json and star_logic.json, as iOS StarStackTests does. */
class StarStackConformanceTest {
    private val dir = File(System.getProperty("microastra.conformance.dir") ?: "../../shared/conformance")

    private fun load(name: String) = JSONObject(File(dir, name).readText())

    private fun JSONObject.objects(key: String) = getJSONArray(key).let { a -> (0 until a.length()).map { a.getJSONObject(it) } }

    private fun sha(b: ByteArray) = MessageDigest.getInstance("SHA-256").digest(b).joinToString("") { "%02x".format(it) }

    private fun hex(s: String) = s.chunked(2).map { it.toInt(16).toByte() }.toByteArray()

    @Test fun engineStarStackFixture() {
        assumeTrue("Host JNI library not configured", StarStackBridge.available)
        val f = load("engine_star_stack.json")
        val codes = f.getJSONObject("status_codes")
        f.objects("cases").forEach { c ->
            val a = c.getJSONArray("frames_hex")
            val frames = (0 until a.length()).map { hex(a.getString(it)) }
            val r = StarStackBridge.stack(frames, c.getInt("width"), c.getInt("height"))
            val name = c.getString("name")
            assertEquals(name, codes.getInt(c.getString("expected_status")), r.status)
            assertEquals(name, c.getInt("expected_reference"), r.referenceFrame)
            assertEquals(name, c.getInt("expected_aligned_mask"), r.alignedMask)
            frames.indices.forEach { i ->
                assertEquals(name, c.getJSONArray("expected_angle_deg").getDouble(i), r.transforms[i].angleDeg, 2e-6)
                assertEquals(name, c.getJSONArray("expected_dx").getDouble(i), r.transforms[i].dx, 2e-6)
                assertEquals(name, c.getJSONArray("expected_dy").getDouble(i), r.transforms[i].dy, 2e-6)
            }
            if (c.isNull("expected_pixels_sha256")) assertNull(name, r.pixels) else assertEquals(name, c.getString("expected_pixels_sha256"), sha(r.pixels!!))
        }
        assertEquals(EngineBridge.INVALID_ARGUMENT, StarStackBridge.stack(listOf(ByteArray(4096)), 64, 64).status)
        val k = Intrinsics.Pinhole(1000.0, 1000.0, 500.0, 400.0, 0.0)
        val angle = StarStackBridge.angle(k, 500.0, 400.0, 1500.0, 400.0, 0.0)
        assertEquals(EngineBridge.OK, angle.status)
        assertEquals(45.0, angle.degrees, 1e-9)
    }

    @Test fun starLogic() {
        val f = load("star_logic.json")
        f.objects("field_of_view").forEach {
            val got = Intrinsics.fieldOfViewDeg(it.getDouble("focal_mm"), it.getDouble("sensor_long_mm"))
            if (it.isNull("expected")) assertNull(got) else assertEquals(it.getDouble("expected"), got!!, 1e-9)
        }
        f.objects("intrinsics").forEach {
            val got = Intrinsics.fromFieldOfView(it.getDouble("fov_deg"), it.getInt("width"), it.getInt("height"), it.getDouble("zoom"))
            if (it.isNull("expected")) {
                assertNull(got)
            } else {
                val e = it.getJSONObject("expected")
                assertEquals(e.getDouble("f"), got!!.fx, 1e-9)
                assertEquals(e.getDouble("f"), got.fy, 1e-9)
                assertEquals(e.getDouble("cx"), got.cx, 0.0)
                assertEquals(e.getDouble("cy"), got.cy, 0.0)
                assertEquals(e.getDouble("u"), got.focalURel, 0.0)
            }
        }
        val p = f.getJSONObject("provenance")
        assertEquals(p.getString("operation"), CaptureMode.STARS.operation)
        assertEquals(p.getString("limitations"), Provenance.limitationsText(CaptureMode.STARS))
        f.objects("format_angle").forEach { assertEquals(it.getString("expected"), Intrinsics.formatAngle(it.getDouble("deg"), it.getDouble("u"))) }
        f.objects("summary").forEach {
            assertEquals(it.getString("expected"),
                StarSummary.message(it.getInt("status"), it.getInt("frames"), it.getInt("aligned"), it.getInt("stars"), it.getInt("width"), it.getInt("height")))
        }
    }
}
