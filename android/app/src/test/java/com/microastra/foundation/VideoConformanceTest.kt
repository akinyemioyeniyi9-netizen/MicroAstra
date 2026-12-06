package com.microastra.foundation

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** B24: runs shared/conformance/video_logic.json, as iOS VideoTests does, plus the video result-set store. */
class VideoConformanceTest {
    private val dir = File(System.getProperty("microastra.conformance.dir") ?: "../../shared/conformance")
    private val f = JSONObject(File(dir, "video_logic.json").readText())

    private fun objects(key: String) = f.getJSONArray(key).let { a -> (0 until a.length()).map { a.getJSONObject(it) } }

    private fun stop(key: String) = VideoStop.entries.single { it.key == key }

    @Test fun bitRateAndSize() {
        objects("bits_per_second").forEach {
            assertEquals(it.toString(), it.getLong("expected"), VideoPlan.bitsPerSecond(it.getInt("width"), it.getInt("height"), it.getInt("frame_rate")))
        }
        objects("choose").forEach { c ->
            val sizes = c.getJSONArray("sizes").let { a -> (0 until a.length()).map { a.getJSONArray(it).let { s -> s.getInt(0) to s.getInt(1) } } }
            val expected = c.optJSONArray("expected")?.let { it.getInt(0) to it.getInt(1) }
            assertEquals(c.toString(), expected, VideoPlan.choose(sizes))
        }
        objects("can_start").forEach { assertEquals(it.getBoolean("expected"), VideoPlan.canStart(it.getInt("allowed_seconds"))) }
    }

    @Test fun wording() {
        objects("clock").forEach { assertEquals(it.getString("expected"), VideoSummary.clock(it.getLong("millis"))) }
        objects("megabytes").forEach { assertEquals(it.getString("expected"), VideoSummary.megabytes(it.getLong("bytes"))) }
        objects("message").forEach {
            assertEquals(it.getString("expected"), VideoSummary.message(it.getLong("duration_ms"), it.getLong("bytes"), it.getInt("width"), it.getInt("height"), stop(it.getString("stop")), it.getInt("allowed_seconds")))
        }
    }

    @Test fun provenance() {
        objects("provenance").forEach {
            val json = VideoSummary.provenance(
                Instrument.valueOf(it.getString("instrument")), it.getLong("created_ms"), it.getString("platform"), it.getString("lens"), it.getString("file"),
                it.getLong("duration_ms"), it.getLong("bytes"), it.getInt("width"), it.getInt("height"), it.getLong("bits_per_second"),
                it.getInt("allowed_seconds"), stop(it.getString("stop")),
            )
            assertEquals(it.getString("expected"), json)
            assertFalse(JSONObject(json).getBoolean("audio"))
        }
    }

    @Test fun microscopeOffersVideoTelescopeDoesNot() {
        assertTrue(CaptureMode.VIDEO in CaptureMode.available(Instrument.Microscope))
        assertFalse(CaptureMode.VIDEO in CaptureMode.available(Instrument.Telescope))
    }

    @Test fun storeCommitsListsAndDeletesAVideoSet() {
        val root = kotlin.io.path.createTempDirectory("videos").toFile()
        try {
            val store = ObservationStore(root)
            val pending = store.beginVideo(Instrument.Microscope, 42)
            // Minimal MP4 header: size, "ftyp", brand.
            pending.file.writeBytes(byteArrayOf(0, 0, 0, 16) + "ftypisom".toByteArray() + ByteArray(4))
            val saved = store.commitVideo(pending, "{\"format\":\"microastra.video.v1\"}")
            assertEquals(saved.video, saved.file)
            assertEquals("video.mp4", saved.file.name)
            assertEquals(listOf(saved.id), store.list().map { it.id })
            assertTrue(saved.provenance!!.isFile)
            assertTrue(store.delete(saved.id))
            assertTrue(store.list().isEmpty())

            val empty = store.beginVideo(Instrument.Microscope, 43)
            assertTrue(runCatching { store.commitVideo(empty, "{}") }.isFailure)
            store.discardVideo(empty)
            val stale = store.beginVideo(Instrument.Microscope, 44)
            assertTrue(stale.directory.isDirectory)
            ObservationStore(root) // recovery removes the uncommitted recording
            assertFalse(stale.directory.exists())
        } finally { root.deleteRecursively() }
    }
}
