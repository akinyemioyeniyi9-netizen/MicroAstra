package com.microastra.foundation

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.security.MessageDigest

/** B26: runs shared/conformance/engine_lucky.json and lucky_logic.json, as iOS LuckyTests does. */
class LuckyConformanceTest {
    private val dir = File(System.getProperty("microastra.conformance.dir") ?: "../../shared/conformance")

    private fun load(name: String) = JSONObject(File(dir, name).readText())

    private fun JSONObject.objects(key: String) = getJSONArray(key).let { a -> (0 until a.length()).map { a.getJSONObject(it) } }

    private fun sha(b: ByteArray) = MessageDigest.getInstance("SHA-256").digest(b).joinToString("") { "%02x".format(it) }

    private fun hex(s: String) = s.chunked(2).map { it.toInt(16).toByte() }.toByteArray()

    @Test fun engineLuckyFixture() {
        assumeTrue("Host JNI library not configured", LuckyBridge.available)
        val f = load("engine_lucky.json")
        val codes = f.getJSONObject("status_codes")
        f.objects("cases").forEach { c ->
            val a = c.getJSONArray("frames_hex")
            val frames = (0 until a.length()).map { hex(a.getString(it)) }
            val r = LuckyBridge.stack(frames, c.getInt("width"), c.getInt("height"), c.getInt("keep_percent"))
            val name = c.getString("name")
            assertEquals(name, codes.getInt(c.getString("expected_status")), r.status)
            assertEquals(name, c.getInt("expected_reference"), r.referenceFrame)
            assertEquals(name, c.getInt("expected_selected_mask"), r.selectedMask)
            assertEquals(name, c.getInt("expected_stacked_mask"), r.stackedMask)
            assertEquals(name, c.getInt("expected_width"), r.width)
            assertEquals(name, c.getInt("expected_height"), r.height)
            frames.indices.forEach { i ->
                assertEquals(name, c.getJSONArray("expected_sharpness").getDouble(i), r.sharpness[i], 2e-6)
                assertEquals(name, c.getJSONArray("expected_dx").getInt(i), r.shifts[i].first)
                assertEquals(name, c.getJSONArray("expected_dy").getInt(i), r.shifts[i].second)
            }
            if (c.isNull("expected_pixels_sha256")) assertNull(name, r.pixels) else assertEquals(name, c.getString("expected_pixels_sha256"), sha(r.pixels!!))
        }
        assertEquals(EngineBridge.INVALID_ARGUMENT, LuckyBridge.stack(listOf(ByteArray(160 * 160)), 160, 160).status)
        assertEquals(EngineBridge.INVALID_ARGUMENT, LuckyBridge.stack(List(2) { ByteArray(160 * 160) }, 160, 160, 5).status)
    }

    @Test fun luckyLogic() {
        val f = load("lucky_logic.json")
        val m = f.getJSONObject("mode")
        val mode = CaptureMode.LUCKY
        assertEquals(m.getString("key"), mode.key)
        assertEquals(m.getString("label"), mode.label)
        assertEquals(m.getInt("frames"), mode.frames)
        assertEquals(m.getInt("keep_percent"), LuckyBridge.KEEP_PERCENT)
        assertEquals(m.getString("operation"), mode.operation)
        assertEquals(m.getString("limitations"), Provenance.limitationsText(mode))
        assertTrue(mode.frames <= LuckyBridge.MAX_FRAMES && mode.frames <= ObservationStore.MAX_ORIGINALS)
        f.objects("summary").forEach {
            assertEquals(it.getString("expected"), LuckySummary.message(it.getInt("status"), it.getInt("frames"), it.getInt("selected"), it.getInt("stacked"),
                it.getInt("reference"), it.getDouble("noise_reference"), it.getDouble("noise_stack"), it.getInt("width"), it.getInt("height")))
        }
        f.objects("record").forEach {
            val used = it.getJSONArray("used").let { a -> (0 until a.length()).map(a::getInt) }
            val record = LuckyRecord(it.getInt("keep_percent"), it.getInt("reference"), used, it.getDouble("noise_reference"), it.getDouble("noise_stack"))
            assertEquals(it.getString("expected"), record.json())
            val p = ProvenanceInput(Instrument.Telescope, 7, "test", mode, "Rear lens", mode.frames, listOf(10L to "ab"), 1, "OK", 1024, 768,
                listOf(0 to 0), null, 920, 664, lucky = record)
            assertTrue(Provenance.json(p).endsWith(",\"lucky\":${it.getString("expected")}}"))
        }
    }
}
