package com.microastra.foundation

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File

/**
 * B20: runs shared/conformance/measurement_logic.json and engine_measurement.json, which iOS
 * MeasurementConformanceTests also runs. Pure logic and synthetic engine data only.
 */
class MeasurementConformanceTest {
    private val dir = File(System.getProperty("microastra.conformance.dir") ?: "../../shared/conformance")

    private fun load(name: String) = JSONObject(File(dir, name).readText())

    private fun JSONObject.objects(key: String) = getJSONArray(key).let { a -> (0 until a.length()).map { a.getJSONObject(it) } }

    private fun geometry(o: JSONObject) = ScaleMeasurement.Geometry(
        o.getString("camera_id"),
        o.getDouble("zoom"),
        if (o.isNull("focus_diopters")) null else o.getDouble("focus_diopters"),
        o.getInt("width"),
        o.getInt("height"),
    )

    private fun calibration(o: JSONObject) = ScaleMeasurement.Calibration(geometry(o), 1.0, 0.01, 1000.0, 10, 0L)

    @Test fun applicability() {
        val f = load("measurement_logic.json")
        val cal = calibration(f.getJSONObject("calibration"))
        f.objects("applicability").forEach {
            assertEquals(it.getString("name"), it.getString("expected"), ScaleMeasurement.applicability(cal, geometry(it.getJSONObject("image"))).code)
        }
        val near = f.getJSONObject("near_focus_calibration")
        val nearCal = calibration(near)
        f.objects("near_focus_applicability").forEach {
            val image = geometry(near).copy(focusDiopters = it.getDouble("image_focus_diopters"))
            assertEquals(it.getString("expected"), ScaleMeasurement.applicability(nearCal, image).code)
        }
    }

    @Test fun burstFocus() {
        load("measurement_logic.json").objects("burst_focus").forEach {
            val a = it.getJSONArray("values")
            val values = (0 until a.length()).map { i -> if (a.isNull(i)) null else a.getDouble(i) }
            val got = ScaleMeasurement.burstFocus(values)
            if (it.isNull("expected")) assertEquals(it.toString(), null, got) else assertEquals(it.toString(), it.getDouble("expected"), got!!, 1e-12)
        }
    }

    @Test fun captureGeometryJson() {
        load("measurement_logic.json").objects("capture_geometry_json").forEach {
            val a = it.getJSONArray("focus")
            val focus = (0 until a.length()).map { i -> if (a.isNull(i)) null else a.getDouble(i).toFloat() }
            val g = CaptureGeometry(it.getString("camera_id"), it.getDouble("zoom").toFloat(), focus, it.getDouble("nearest_focus").toFloat(), it.getString("focus_unit"),
                if (it.has("field_of_view_deg")) it.getDouble("field_of_view_deg") else null)
            assertEquals(it.getString("expected"), g.json())
            JSONObject(g.json())
            val p = ProvenanceInput(Instrument.Microscope, 1L, "android", CaptureMode.SINGLE, "Rear lens", 1, emptyList(), null, null, null, null, null, null, null, null)
            val plain = Provenance.json(p)
            assertEquals(plain.dropLast(1) + ",\"geometry\":${g.json()}}", Provenance.json(p.copy(geometry = g)))
            JSONObject(Provenance.json(p.copy(geometry = g)))
        }
    }

    @Test fun formatting() {
        val f = load("measurement_logic.json")
        f.objects("format_length").forEach {
            assertEquals(it.getString("expected"), ScaleMeasurement.formatLength(it.getDouble("um"), it.getDouble("u_um")))
        }
        f.objects("format_bar").forEach { assertEquals(it.getString("expected"), ScaleMeasurement.formatBar(it.getDouble("um"))) }
    }

    @Test fun engineMeasurementFixture() {
        assumeTrue("Host JNI library not configured", MeasurementBridge.available)
        val f = load("engine_measurement.json")
        val codes = f.getJSONObject("status_codes")
        f.objects("calibration").forEach {
            val hex = it.getString("pixels_hex")
            val pixels = ByteArray(hex.length / 2) { i -> hex.substring(2 * i, 2 * i + 2).toInt(16).toByte() }
            val seg = it.getJSONArray("segment").let { a -> DoubleArray(4) { i -> a.getDouble(i) } }
            val r = MeasurementBridge.calibrate(pixels, it.getInt("width"), it.getInt("height"), seg, it.getDouble("pitch_um"), it.getDouble("pitch_u_um"))
            assertEquals(it.getString("name"), codes.getInt(it.getString("expected_status")), r.status)
            if (r.status == EngineBridge.OK) {
                assertEquals(it.getDouble("true_period_px"), r.periodPx, it.getDouble("period_tolerance_px"))
                assertTrue(r.periodUPx > 0 && r.umPerPxU > 0)
                assertEquals(it.getDouble("pitch_um") / r.periodPx, r.umPerPx, 1e-9)
            } else {
                assertEquals(0.0, r.umPerPx, 0.0)
            }
        }
        f.objects("length").forEach {
            val p = it.getJSONArray("points")
            val r = MeasurementBridge.measure(it.getDouble("um_per_px"), it.getDouble("um_per_px_u"), p.getDouble(0), p.getDouble(1), p.getDouble(2), p.getDouble(3), it.getDouble("point_u_px"))
            assertEquals(EngineBridge.OK, r.status)
            assertEquals(it.getDouble("length_um"), r.lengthUm, 1e-9)
            assertEquals(it.getDouble("length_u_um"), r.lengthUUm, 1e-9)
        }
        f.objects("scale_bar").forEach {
            val r = MeasurementBridge.scaleBar(it.getDouble("um_per_px"), it.getInt("width"), it.getDouble("fraction"))
            assertEquals(EngineBridge.OK, r.status)
            assertEquals(it.getDouble("length_um"), r.lengthUm, 1e-9)
        }
        assertEquals(EngineBridge.INVALID_ARGUMENT, MeasurementBridge.scaleBar(0.0, 100).status)
    }
}

class CalibrationStoreTest {
    @org.junit.Test fun roundTripReplaceAndDelete() {
        val dir = java.nio.file.Files.createTempDirectory("cal").toFile()
        val store = CalibrationStore(java.io.File(dir, "calibrations.json"))
        assertEquals(emptyList<ScaleMeasurement.Calibration>(), store.load())
        val g = ScaleMeasurement.Geometry("0", 2.0, 10.0, 4000, 3000)
        val a = ScaleMeasurement.Calibration(g, 1.5, 0.01, 1000.0, 12, 1L)
        val b = ScaleMeasurement.Calibration(g.copy(focusDiopters = null), 1.6, 0.02, 100.0, 9, 2L)
        store.add(a)
        store.add(b)
        assertEquals(listOf(a, b), store.load())
        assertEquals(a, store.applicable(g))
        assertEquals(null, store.applicable(g.copy(focusDiopters = 12.0)))
        val a2 = a.copy(umPerPx = 1.51, createdEpochMs = 3L)
        store.add(a2)
        assertEquals(listOf(b, a2), store.load())
        store.delete(b)
        assertEquals(listOf(a2), store.load())
        java.io.File(dir, "calibrations.json").writeText("not json")
        assertEquals(emptyList<ScaleMeasurement.Calibration>(), store.load())
        dir.deleteRecursively()
    }
}
