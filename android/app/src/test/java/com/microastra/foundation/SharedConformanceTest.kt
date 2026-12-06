package com.microastra.foundation

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.security.MessageDigest

/**
 * Runs the cases in shared/conformance/ (JSON), which iOS SharedConformanceTests also runs,
 * so the two native apps cannot silently disagree. Pure logic and synthetic engine data only.
 */
class SharedConformanceTest {
    private val dir = File(System.getProperty("microastra.conformance.dir") ?: "../../shared/conformance")

    private fun load(name: String) = JSONObject(File(dir, name).readText())

    private fun JSONArray.objects() = (0 until length()).map { getJSONObject(it) }

    private fun JSONArray.arrays() = (0 until length()).map { getJSONArray(it) }

    private fun JSONArray.strings() = (0 until length()).map { getString(it) }

    private fun text(parts: JSONArray) = parts.arrays().joinToString("") { it.getString(0).repeat(it.getInt(1)) }

    private fun JSONObject.optDoubleOrNull(key: String) = if (has(key) && !isNull(key)) getDouble(key) else null

    @Test fun instrumentFormat() {
        val f = load("app_logic.json").getJSONObject("instrument_format")
        f.getJSONArray("zoom").arrays().forEach { assertEquals(it.getString(1), InstrumentFormat.zoom(it.getDouble(0).toFloat())) }
        f.getJSONArray("percent").arrays().forEach { assertEquals(it.getString(1), InstrumentFormat.percent(it.getDouble(0).toFloat())) }
        f.getJSONArray("iso").arrays().forEach { assertEquals(it.getString(1), InstrumentFormat.iso(it.getDouble(0))) }
        f.getJSONArray("exposure_ns").arrays().forEach { assertEquals(it.getString(1), InstrumentFormat.exposure(it.getDouble(0))) }
        f.getJSONArray("bytes").arrays().forEach { assertEquals(it.getString(1), InstrumentFormat.bytes(it.getLong(0))) }
    }

    @Test fun nativeBufferRequiredBytes() {
        load("app_logic.json").getJSONArray("native_buffer_required_bytes").objects().forEach {
            val a = it.getJSONArray("args")
            val got = NativeBufferContract.requiredBytes(a.getInt(0), a.getInt(1), a.getInt(2), a.getInt(3), a.getInt(4))
            if (it.isNull("expected")) assertNull(a.toString(), got) else assertEquals(a.toString(), it.getLong("expected"), got)
        }
    }

    @Test fun captureLayout() {
        val f = load("app_logic.json").getJSONObject("capture_layout")
        f.getJSONArray("mode").arrays().forEach {
            val mode = CaptureLayout.mode(it.getBoolean(0), it.getBoolean(1))
            assertEquals(it.getString(2), if (mode == CaptureLayout.Mode.CAMERA) "camera" else "browse")
        }
        f.getJSONArray("layout").objects().forEach {
            val available = it.getDouble("available").toFloat()
            val banner = it.getDouble("banner").toFloat()
            assertEquals(it.getDouble("preview").toFloat(), CaptureLayout.previewHeight(available, banner), 1e-4f)
            assertEquals(it.getBoolean("fits"), CaptureLayout.fitsWithoutScrolling(available, banner))
        }
    }

    @Test fun displayModels() {
        val f = load("app_logic.json")
        f.getJSONArray("telescope_display").objects().forEach { c ->
            var d = TelescopeDisplay()
            c.getJSONArray("steps").arrays().forEach { s ->
                d = if (s.getString(0) == "pan") d.pan(s.getDouble(1).toFloat(), s.getDouble(2).toFloat()) else d.zoomBy(s.getDouble(1).toFloat())
            }
            val e = c.getJSONArray("expected")
            assertEquals(TelescopeDisplay(e.getDouble(0).toFloat(), e.getDouble(1).toFloat(), e.getDouble(2).toFloat()), d)
        }
        f.getJSONArray("microscope_display").objects().forEach { c ->
            var d = MicroscopeDisplay()
            c.getJSONArray("steps").arrays().forEach { s ->
                d = if (s.getString(0) == "zoomBy") d.zoomBy(s.getDouble(1).toFloat()) else d.contrastBy(s.getDouble(1).toFloat())
            }
            val e = c.getJSONArray("expected")
            assertEquals(MicroscopeDisplay(e.getDouble(0).toFloat(), e.getDouble(1).toFloat()), d)
        }
    }

    @Test fun capturePlanReview() {
        val f = load("app_logic.json").getJSONObject("capture_plan")
        val base = f.getJSONObject("base_profile")
        fun range(o: JSONObject, key: String) = o.getJSONArray(key).let { NumericRange(it.getDouble(0), it.getDouble(1)) }
        f.getJSONArray("cases").objects().forEach { c ->
            val p = JSONObject(base.toString())
            val over = c.getJSONObject("profile")
            over.keys().forEach { p.put(it, over.get(it)) }
            val profile = CameraProfile(p.getString("id"), "Rear", Reported.valueOf(p.getString("jpeg")), Reported.valueOf(p.getString("raw")),
                Reported.valueOf(p.getString("burst")), range(p, "focus"), "dioptres", range(p, "iso"), range(p, "exposure_ns"), listOf(4.0))
            val q = c.getJSONObject("request")
            val request = CaptureRequestPlan(q.getString("camera_id"), q.optBoolean("prefer_raw", false), q.optInt("frames", 1),
                q.optDoubleOrNull("focus"), q.optDoubleOrNull("iso"), q.optDoubleOrNull("exposure_ns"))
            val review = AdvancedCapturePlan.review(profile, request)
            val e = c.getJSONObject("expected")
            val name = c.getString("name")
            assertEquals(name, if (e.isNull("format")) null else e.getString("format"), review.format?.name)
            assertEquals(name, e.getJSONArray("issues").strings(), review.issues)
            assertEquals(name, e.getJSONArray("notes").strings(), review.notes)
        }
    }

    @Test fun microscopyMissingEvidence() {
        load("app_logic.json").getJSONArray("microscopy_missing").objects().forEach { c ->
            val present = c.getJSONArray("present").strings().toSet()
            fun state(key: String) = if (key in present) EvidenceState.PRESENT_UNVERIFIED else EvidenceState.NOT_AVAILABLE
            val evidence = MicroscopyEvidence(state("original"), state("geometry"), state("focus"), state("scaleReference"),
                state("uncertainty"), state("resolvedStructures"), state("multipleViews"))
            val op = MicroscopyOperation.valueOf(c.getString("operation"))
            assertEquals(c.getJSONArray("expected").strings(), MicroscopyReadiness.missing(op, evidence))
        }
    }

    @Test fun noteBounding() {
        val f = load("app_logic.json").getJSONObject("note_bounding")
        assertEquals(f.getInt("max_utf16_units"), LaboratoryRecord.MAX_NOTE_UNITS)
        assertEquals(MicroscopyNote.MAX_LENGTH, LaboratoryRecord.MAX_NOTE_UNITS)
        f.getJSONArray("cases").objects().forEach { c ->
            val input = text(c.getJSONArray("input"))
            val expected = text(c.getJSONArray("expected"))
            assertEquals(c.getString("name"), expected, LaboratoryRecord.boundedNote(input))
            assertEquals(c.getString("name"), expected, MicroscopyNote.bounded(input))
        }
    }

    @Test fun laboratoryHistoryAndReport() {
        val f = load("app_logic.json").getJSONObject("laboratory")
        fun observation(o: JSONObject) = Observation(o.getString("id"), Instrument.valueOf(o.getString("instrument")), o.getLong("created_millis"), File("unused"))
        val items = f.getJSONArray("items").objects().map(::observation)
        val history = f.getJSONObject("history")
        history.keys().forEach { key ->
            assertEquals(key, history.getJSONArray(key).strings(), LaboratoryRecord.history(items, LaboratoryFilter.valueOf(key)).map { it.id })
        }
        val r = f.getJSONObject("report")
        assertEquals(r.getString("expected"), LaboratoryRecord.report(observation(r), r.getString("note")))
    }

    @Test fun astronomyPlanning() {
        val f = load("app_logic.json").getJSONObject("astronomy")
        f.getJSONArray("eligible_when_acknowledged").strings().forEach {
            assertTrue(it, AstronomyPlan(AstronomyTarget.valueOf(it), 1, true).eligibleForPlanning())
            assertFalse(it, AstronomyPlan(AstronomyTarget.valueOf(it), 1, false).eligibleForPlanning())
        }
        f.getJSONArray("not_eligible").strings().forEach { assertFalse(it, AstronomyPlan(AstronomyTarget.valueOf(it), 1, true).eligibleForPlanning()) }
        val limits = f.getJSONObject("limitations")
        limits.keys().forEach { assertEquals(it, limits.getString(it), AstronomyPlan(AstronomyTarget.valueOf(it)).limitations()) }
    }

    /** Safety restrictions stay in force on both platforms until the B15 ledger authorises them. */
    @Test fun restrictionsMatchAcrossPlatforms() {
        val f = load("app_logic.json").getJSONObject("restricted")
        assertEquals(f.getInt("microscopy_operations"), MicroscopyOperation.entries.size)
        assertEquals(f.getInt("astronomy_operations"), AstronomyOperation.entries.size)
        assertEquals(f.getInt("scientific_outputs"), ScientificOutput.entries.size)
        assertEquals(f.getInt("image_origins"), ImageOrigin.entries.size)
        assertEquals(f.getBoolean("telescope_live_available"), TelescopeSafety.liveAvailable())
        assertTrue(MicroscopyOperation.entries.none { MicroscopyReadiness.available(it) })
        assertTrue(AstronomyOperation.entries.none { AstronomyReadiness.available(it) })
        assertTrue(ScientificOutput.entries.none { o -> ImageOrigin.entries.any { ScientificIntegrity.outputAvailable(o, it) } })
    }

    /** The C++ engine, called through the real JNI bridge built for the host, reproduces the Python oracle. */
    @Test fun engineRegistrationFixture() {
        val required = System.getProperty("microastra.require.jni").orEmpty().isNotEmpty()
        if (!EngineBridge.available) {
            assertFalse("CI must provide MICROASTRA_HOST_JNI (desktop build of the JNI bridge)", required)
            assumeTrue("Host JNI engine not provided", false)
        }
        assertEquals(2047L, EngineBridge.flags())
        load("engine_registration.json").getJSONArray("cases").objects().forEach { c ->
            val name = c.getString("name")
            val width = c.getInt("width")
            val height = c.getInt("height")
            val radius = c.getInt("radius")
            val frames = c.getJSONArray("frames_hex").strings().map { hex -> ByteArray(hex.length / 2) { hex.substring(2 * it, 2 * it + 2).toInt(16).toByte() } }
            val stack = EngineBridge.alignedStack(frames, width, height, radius)
            if (c.getString("expected_status") == "OK") {
                assertEquals(name, EngineBridge.OK, stack.status)
                val shifts = c.getJSONArray("expected_shifts").arrays().map { it.getInt(0) to it.getInt(1) }
                assertEquals(name, shifts, stack.shifts)
                val digest = MessageDigest.getInstance("SHA-256").digest(stack.pixels!!).joinToString("") { "%02x".format(it) }
                assertEquals(name, c.getString("expected_stack_sha256"), digest)
                assertEquals(name, EngineBridge.Registration(EngineBridge.OK, shifts[1].first, shifts[1].second),
                    EngineBridge.register(frames[0], frames[1], width, height, radius))
            } else {
                assertEquals(name, EngineBridge.AMBIGUOUS, stack.status)
                assertNull(name, stack.pixels)
            }
        }
        assertEquals(EngineBridge.INVALID_ARGUMENT, EngineBridge.register(ByteArray(2), ByteArray(2), 1, 2, 1).status)
    }

    /** Two-level burst stack through the real JNI bridge matches the Python oracle. */
    @Test fun engineBurstFixture() {
        val required = System.getProperty("microastra.require.jni").orEmpty().isNotEmpty()
        if (!EngineBridge.available) {
            assertFalse("CI must provide MICROASTRA_HOST_JNI (desktop build of the JNI bridge)", required)
            assumeTrue("Host JNI engine not provided", false)
        }
        load("engine_burst.json").getJSONArray("cases").objects().forEach { c ->
            val name = c.getString("name")
            val width = c.getInt("width")
            val height = c.getInt("height")
            val frames = c.getJSONArray("frames_hex").strings().map { hex -> ByteArray(hex.length / 2) { hex.substring(2 * it, 2 * it + 2).toInt(16).toByte() } }
            val burst = EngineBridge.burstStack(frames, width, height)
            if (c.getString("expected_status") == "OK") {
                assertEquals(name, EngineBridge.OK, burst.status)
                assertEquals(name, c.getJSONArray("expected_shifts").arrays().map { it.getInt(0) to it.getInt(1) }, burst.shifts)
                assertEquals(name, c.getInt("expected_width"), burst.width)
                assertEquals(name, c.getInt("expected_height"), burst.height)
                val digest = MessageDigest.getInstance("SHA-256").digest(burst.pixels!!).joinToString("") { "%02x".format(it) }
                assertEquals(name, c.getString("expected_stack_sha256"), digest)
            } else {
                assertEquals(name, EngineBridge.AMBIGUOUS, burst.status)
                assertNull(name, burst.pixels)
            }
        }
        assertEquals(EngineBridge.INVALID_ARGUMENT, EngineBridge.burstStack(listOf(ByteArray(4), ByteArray(4)), 2, 2).status)
    }

    private fun JSONObject.intOrNull(key: String) = if (isNull(key)) null else getInt(key)

    private fun JSONArray.floatOrNull(i: Int) = if (isNull(i)) null else getDouble(i).toFloat()

    /** Capture path rules: modes, grey conversion, working size, lens choice, start gate, summary, provenance. */
    @Test fun captureLogic() {
        val f = load("app_logic.json").getJSONObject("capture")
        assertEquals(f.getJSONObject("modes").getInt("single"), CaptureMode.SINGLE.frames)
        assertEquals(f.getJSONObject("modes").getInt("stack"), CaptureMode.STACK.frames)
        f.getJSONArray("luma").arrays().forEach { c ->
            assertEquals(c.toString(), c.getInt(3), Gray8.luma(c.getInt(0), c.getInt(1), c.getInt(2)))
            val argb = (0xff shl 24) or (c.getInt(0) shl 16) or (c.getInt(1) shl 8) or c.getInt(2)
            assertEquals(c.toString(), c.getInt(3), Gray8.fromArgb(intArrayOf(argb))[0].toInt() and 255)
        }
        f.getJSONArray("working_size").arrays().forEach { c ->
            val expected = if (c.isNull(2)) null else c.getJSONArray(2).let { it.getInt(0) to it.getInt(1) }
            assertEquals(c.toString(), expected, Gray8.workingSize(c.getInt(0), c.getInt(1)))
        }
        f.getJSONArray("lens_choice").objects().forEach { c ->
            val lenses = c.getJSONArray("lenses").arrays().map { LensInfo(it.getString(0), it.getDouble(1).toFloat(), it.floatOrNull(2)) }
            for (instrument in Instrument.entries) {
                val expected = if (c.isNull(instrument.name)) null else c.getString(instrument.name)
                assertEquals(c.toString(), expected, LensChoice.choose(instrument, lenses)?.id)
            }
        }
        val focus = f.getJSONObject("focus_conversion")
        focus.getJSONArray("diopters").arrays().forEach { c -> assertEquals(c.toString(), c.floatOrNull(1), LensChoice.closestFocusFromDiopters(c.floatOrNull(0))) }
        focus.getJSONArray("millimetres").arrays().forEach { c -> assertEquals(c.toString(), c.floatOrNull(1), LensChoice.closestFocusFromMillimetres(c.floatOrNull(0))) }
        f.getJSONArray("start_gate").arrays().forEach { c ->
            val instrument = Instrument.valueOf(c.getString(0))
            assertEquals(c.toString(), c.getBoolean(5), CameraStartGate.canStart(instrument, c.getBoolean(1), c.getBoolean(2), c.getBoolean(3), c.getBoolean(4)))
            assertEquals(instrument == Instrument.Telescope, CameraStartGate.needsSunCheck(instrument))
        }
        f.getJSONArray("largest_shift").arrays().forEach { c ->
            val shifts = c.getJSONArray(0).arrays().map { it.getInt(0) to it.getInt(1) }
            assertEquals(c.toString(), c.getString(1), StackSummary.formatShift(StackSummary.largestShift(shifts)))
        }
        assertEquals(f.getString("sha256_of_x"), sha256Hex("x".toByteArray()))
        f.getJSONArray("provenance").objects().forEach { c ->
            val i = c.getJSONObject("input")
            fun pairs(key: String) = if (i.isNull(key)) null else i.getJSONArray(key).arrays().map { it.getInt(0) to it.getInt(1) }
            val input = ProvenanceInput(
                Instrument.valueOf(i.getString("instrument")), i.getLong("created_ms"), i.getString("platform"),
                CaptureMode.entries.single { it.key == i.getString("mode") }, i.getString("lens"), i.getInt("frames_requested"),
                i.getJSONArray("originals").arrays().map { it.getLong(0) to it.getString(1) },
                i.intOrNull("engine_abi"), if (i.isNull("engine_status")) null else i.getString("engine_status"),
                i.intOrNull("working_width"), i.intOrNull("working_height"), pairs("shifts"), i.intOrNull("failed_frame"),
                i.intOrNull("result_width"), i.intOrNull("result_height"),
            )
            assertEquals(c.getString("expected"), Provenance.json(input))
            JSONObject(Provenance.json(input))
        }
    }
}
