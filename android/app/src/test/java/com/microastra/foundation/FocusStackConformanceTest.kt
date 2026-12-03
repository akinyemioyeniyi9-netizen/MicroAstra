package com.microastra.foundation

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.security.MessageDigest

/** B21: runs shared/conformance/engine_focus_stack.json and focus_video_logic.json, as iOS FocusStackTests does. */
class FocusStackConformanceTest {
    private val dir = File(System.getProperty("microastra.conformance.dir") ?: "../../shared/conformance")

    private fun load(name: String) = JSONObject(File(dir, name).readText())

    private fun JSONObject.objects(key: String) = getJSONArray(key).let { a -> (0 until a.length()).map { a.getJSONObject(it) } }

    private fun doubles(o: JSONObject, key: String) = o.getJSONArray(key).let { a -> (0 until a.length()).map { a.getDouble(it) } }

    private fun sha(b: ByteArray) = MessageDigest.getInstance("SHA-256").digest(b).joinToString("") { "%02x".format(it) }

    @Test fun engineFocusStackFixture() {
        assumeTrue("Host JNI library not configured", FocusStackBridge.available)
        load("engine_focus_stack.json").objects("cases").forEach { c ->
            val hex = c.getJSONArray("frames_hex")
            val frames = (0 until hex.length()).map { i -> hex.getString(i).chunked(2).map { it.toInt(16).toByte() }.toByteArray() }
            val r = FocusStackBridge.stack(frames, c.getInt("width"), c.getInt("height"))
            assertEquals(EngineBridge.OK, r.status)
            assertEquals(c.getInt("expected_width"), r.width)
            assertEquals(c.getInt("expected_height"), r.height)
            assertEquals(c.getInt("expected_reference_frame"), r.referenceFrame)
            val shifts = c.getJSONArray("expected_shifts")
            assertEquals((0 until shifts.length()).map { shifts.getJSONArray(it).let { s -> s.getInt(0) to s.getInt(1) } }, r.shifts)
            assertEquals(c.getLong("expected_undetermined"), r.undeterminedPixels)
            assertEquals(c.getString("expected_stack_sha256"), sha(r.pixels!!))
            assertEquals(c.getString("expected_index_sha256"), sha(r.index!!))
        }
        assertEquals(EngineBridge.INVALID_ARGUMENT, FocusStackBridge.stack(listOf(ByteArray(4), ByteArray(4)), 2, 2).status)
    }

    @Test fun captureLogic() {
        val f = load("focus_video_logic.json")
        f.objects("positions").forEach { assertEquals(it.toString(), doubles(it, "expected"), FocusSweep.positions(it.getDouble("start"), it.getDouble("end"), it.getInt("count"))) }
        f.objects("android_diopters").forEach {
            assertEquals(it.toString(), doubles(it, "expected"), FocusSweep.androidDiopters(it.getDouble("minimum_focus"), it.getDouble("far"), it.getInt("count")))
        }
        f.objects("video_allowed_seconds").forEach {
            assertEquals(it.toString(), it.getInt("expected"), VideoPolicy.allowedSeconds(it.getLong("bits_per_second"), it.getLong("free_bytes")))
        }
        f.objects("video_estimated_bytes").forEach {
            assertEquals(it.getLong("expected"), VideoPolicy.estimatedBytes(it.getLong("bits_per_second"), it.getInt("seconds")))
        }
    }
}
