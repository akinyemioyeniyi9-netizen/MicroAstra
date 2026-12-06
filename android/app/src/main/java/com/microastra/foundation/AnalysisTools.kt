package com.microastra.foundation

import android.graphics.Bitmap
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.Locale
import kotlin.math.hypot

/** Analysis tools offered on a Microscope result. Mirrors ios/Sources/AnalysisTools.swift. */
enum class AnalysisTool(val title: String) {
    CALIBRATE("Calibrate scale"),
    MEASURE("Measure length"),
    COUNT("Count objects"),
    ANGLE("Measure angle"),
    ;

    companion object {
        /** Tools offered on a result: scale, length and counting for the Microscope; angles on the sky for the Telescope. */
        fun available(instrument: Instrument): List<AnalysisTool> =
            if (instrument == Instrument.Microscope) listOf(CALIBRATE, MEASURE, COUNT) else listOf(ANGLE)
    }
}

/** Known-pitch targets the user can photograph. Pitch tolerance assumed 1 % (typical printed ruler or stage micrometer). */
private val targets = listOf(
    1000.0 to "1 mm ruler",
    100.0 to "0.1 mm scale",
    10.0 to "10 µm micrometer",
)
private const val TARGET_RELATIVE_TOLERANCE = 0.01
private const val POINT_UNCERTAINTY_PX = 0.5

internal fun grayBitmap(image: AnalysisImage): Bitmap {
    val argb = IntArray(image.pixels.size) { i -> val v = image.pixels[i].toInt() and 255; (0xff shl 24) or (v shl 16) or (v shl 8) or v }
    return Bitmap.createBitmap(argb, image.width, image.height, Bitmap.Config.ARGB_8888)
}

/** Why no calibrated value is shown for this image, in plain language. */
internal fun calibrationReason(geometry: ScaleMeasurement.Geometry?, store: CalibrationStore): String {
    if (geometry == null) return "This capture did not report its camera geometry, so no scale can be applied."
    val all = store.load()
    if (all.isEmpty()) return "No scale calibration yet. Photograph a ruler or stage micrometer at the same zoom and focus, then use Calibrate scale."
    val nearest = all.filter { it.geometry.cameraId == geometry.cameraId }.maxByOrNull { it.createdEpochMs } ?: all.maxBy { it.createdEpochMs }
    return ScaleMeasurement.applicability(nearest, geometry).message + " Recalibrate at this zoom and focus to measure."
}

@Composable
fun AnalysisScreen(
    tool: AnalysisTool,
    accent: Color,
    image: AnalysisImage,
    geometry: ScaleMeasurement.Geometry?,
    calibrations: CalibrationStore,
    onBack: () -> Unit,
    intrinsics: Intrinsics.Pinhole? = null,
) {
    val colors = LocalBrandColors.current
    val scope = rememberCoroutineScope()
    val bitmap = remember(image) { grayBitmap(image) }
    var a by remember(image) { mutableStateOf(Offset(image.width * .25f, image.height * .5f)) }
    var b by remember(image) { mutableStateOf(Offset(image.width * .75f, image.height * .5f)) }
    var selected by remember { mutableIntStateOf(1) }
    var view by remember { mutableStateOf(IntSize.Zero) }
    var target by remember { mutableDoubleStateOf(targets.first().first) }
    var scale by remember(image) { mutableStateOf<MeasurementBridge.Scale?>(null) }
    var busy by remember { mutableStateOf(false) }
    var note by remember { mutableStateOf("") }
    var calibrationVersion by remember { mutableIntStateOf(0) }
    val applicable = remember(geometry, calibrationVersion) { geometry?.let { calibrations.applicable(it) } }

    fun clamp(p: Offset) = Offset(p.x.coerceIn(0f, image.width - 1f), p.y.coerceIn(0f, image.height - 1f))
    fun toImage(p: Offset) = if (view.width == 0) p else Offset(p.x * image.width / view.width, p.y * image.height / view.height)
    fun toView(p: Offset) = if (view.width == 0) p else Offset(p.x * view.width / image.width, p.y * view.height / image.height)
    fun nudge(dx: Float, dy: Float) {
        if (selected == 0) a = clamp(a + Offset(dx, dy)) else b = clamp(b + Offset(dx, dy))
        scale = null
    }

    Column(Modifier.fillMaxSize().safeDrawingPadding()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
            RoundIconButton(Glyph.BACK, "Back", true, onBack)
            Text(tool.title, style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold), color = colors.text,
                modifier = Modifier.weight(1f).padding(start = 8.dp).semantics { heading() })
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(
                Modifier.fillMaxWidth().aspectRatio(image.width.toFloat() / image.height).clip(RoundedCornerShape(16.dp)).background(Color.Black)
                    .border(1.dp, accent.copy(alpha = .5f), RoundedCornerShape(16.dp)).onSizeChanged { view = it }
                    .semantics {
                        contentDescription = "Grey working image with a measuring line from " +
                            String.format(Locale.ROOT, "%.0f, %.0f to %.0f, %.0f pixels. Drag the ends, or use the nudge buttons below.", a.x, a.y, b.x, b.y)
                    }
                    .pointerInput(image) {
                        detectTapGestures { pos ->
                            val p = toImage(pos)
                            selected = if (hypot(p.x - a.x, p.y - a.y) <= hypot(p.x - b.x, p.y - b.y)) 0 else 1
                        }
                    }
                    .pointerInput(image) {
                        detectDragGestures(onDragStart = { pos ->
                            val p = toImage(pos)
                            selected = if (hypot(p.x - a.x, p.y - a.y) <= hypot(p.x - b.x, p.y - b.y)) 0 else 1
                        }) { change, drag ->
                            change.consume()
                            val d = Offset(drag.x * image.width / view.width.coerceAtLeast(1), drag.y * image.height / view.height.coerceAtLeast(1))
                            nudge(d.x, d.y)
                        }
                    },
            ) {
                Image(bitmap.asImageBitmap(), contentDescription = null, contentScale = ContentScale.FillBounds, modifier = Modifier.fillMaxSize())
                Canvas(Modifier.fillMaxSize()) {
                    val pa = toView(a)
                    val pb = toView(b)
                    drawLine(Color.Black.copy(alpha = .6f), pa, pb, strokeWidth = 5f, cap = StrokeCap.Round)
                    drawLine(accent, pa, pb, strokeWidth = 2.5f, cap = StrokeCap.Round)
                    listOf(pa, pb).forEachIndexed { i, p ->
                        drawCircle(Color.Black.copy(alpha = .6f), radius = 14f, center = p, style = Stroke(5f))
                        drawCircle(if (i == selected) Color.White else accent, radius = 14f, center = p, style = Stroke(2.5f))
                    }
                    val cal = applicable
                    if (cal != null && view.width > 0) {
                        val bar = MeasurementBridge.scaleBar(cal.umPerPx, image.width)
                        if (bar.status == EngineBridge.OK) {
                            val len = (bar.lengthPx * view.width / image.width).toFloat()
                            val y = size.height - 18f
                            drawLine(Color.Black.copy(alpha = .7f), Offset(16f, y), Offset(16f + len, y), strokeWidth = 9f)
                            drawLine(Color.White, Offset(16f, y), Offset(16f + len, y), strokeWidth = 5f)
                        }
                    }
                }
                applicable?.let { cal ->
                    val bar = MeasurementBridge.scaleBar(cal.umPerPx, image.width)
                    if (bar.status == EngineBridge.OK) {
                        Text(ScaleMeasurement.formatBar(bar.lengthUm), color = Color.White, style = MaterialTheme.typography.labelMedium,
                            modifier = Modifier.align(Alignment.BottomStart).padding(start = 16.dp, bottom = 22.dp)
                                .semantics { contentDescription = "Scale bar ${ScaleMeasurement.formatBar(bar.lengthUm)}" })
                    }
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f)) { InstrumentSegments(listOf(0 to "End A", 1 to "End B"), selected, accent) { selected = it } }
                RoundIconButton(Glyph.LEFT, "Move selected end left") { nudge(-1f, 0f) }
                RoundIconButton(Glyph.UP, "Move selected end up") { nudge(0f, -1f) }
                RoundIconButton(Glyph.DOWN, "Move selected end down") { nudge(0f, 1f) }
                RoundIconButton(Glyph.RIGHT, "Move selected end right") { nudge(1f, 0f) }
            }
            val lengthPx = hypot(b.x - a.x, b.y - a.y)
            GlassPanel(Modifier.fillMaxWidth(), corner = 18.dp) {
                Column(Modifier.padding(14.dp).semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    when (tool) {
                        AnalysisTool.CALIBRATE -> {
                            Text("Photograph a ruler or stage micrometer at the zoom and focus you will measure with. Draw the line across at least 5 graduations.",
                                style = MaterialTheme.typography.bodyMedium, color = colors.text)
                            InstrumentSegments(targets, target, accent) { target = it; scale = null }
                            val s = scale
                            Text(
                                when {
                                    s == null -> String.format(Locale.ROOT, "Line %.1f px. Tap Measure scale.", lengthPx)
                                    s.status == EngineBridge.OK -> "1 px = ${ScaleMeasurement.formatLength(s.umPerPx, s.umPerPxU)} from ${s.graduations} graduations" +
                                        (if (kotlin.math.abs(s.angleCorrectionDeg) >= 1) String.format(Locale.ROOT, " (line corrected by %.1f°)", s.angleCorrectionDeg) else "") + "."
                                    s.status == EngineBridge.AMBIGUOUS -> "No regular graduations found along the line. Draw it across at least 5 evenly spaced graduations."
                                    else -> "The line must be 32 to 4096 px long and inside the image."
                                },
                                style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium), color = colors.text,
                            )
                            if (geometry == null || geometry.focusDiopters == null) {
                                Text(
                                    if (geometry == null) "This capture did not report its camera geometry, so a calibration cannot be tied to it."
                                    else "This camera did not report a steady focus distance for this capture, so a calibration cannot be tied to it.",
                                    style = MaterialTheme.typography.bodySmall, color = colors.secondaryText,
                                )
                            }
                            Text("Assumes the target's pitch is accurate to 1 %. Uncertainty is statistical (k=2) and does not yet include lens distortion. Unvalidated until checked on this phone.",
                                style = MaterialTheme.typography.bodySmall, color = colors.secondaryText)
                            if (note.isNotEmpty()) Text(note, style = MaterialTheme.typography.bodySmall, color = colors.text)
                        }
                        AnalysisTool.COUNT -> Unit // shown by CountScreen
                        AnalysisTool.ANGLE -> {
                            val k = intrinsics
                            if (k == null) {
                                Text(String.format(Locale.ROOT, "Line %.1f px. No angle.", lengthPx), style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium), color = colors.text)
                                Text("This capture did not report the lens field of view, so angles cannot be worked out.", style = MaterialTheme.typography.bodySmall, color = colors.secondaryText)
                            } else {
                                val m = StarStackBridge.angle(k, a.x.toDouble(), a.y.toDouble(), b.x.toDouble(), b.y.toDouble(), POINT_UNCERTAINTY_PX)
                                Text(if (m.status == EngineBridge.OK) Intrinsics.formatAngle(m.degrees, m.uncertaintyDegrees) else "Angle unavailable.",
                                    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold), color = colors.text)
                                Text("Angle on the sky between the two ends. Uses the lens field of view the phone reports, assumes no lens distortion and a 3 % focal uncertainty. Unvalidated until checked on this phone against a known separation.",
                                    style = MaterialTheme.typography.bodySmall, color = colors.secondaryText)
                            }
                        }
                        AnalysisTool.MEASURE -> {
                            val cal = applicable
                            if (cal == null) {
                                Text(String.format(Locale.ROOT, "Line %.1f px. No calibrated length.", lengthPx), style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium), color = colors.text)
                                Text(calibrationReason(geometry, calibrations), style = MaterialTheme.typography.bodySmall, color = colors.secondaryText)
                            } else {
                                val m = MeasurementBridge.measure(cal.umPerPx, cal.umPerPxU, a.x.toDouble(), a.y.toDouble(), b.x.toDouble(), b.y.toDouble(), POINT_UNCERTAINTY_PX)
                                Text(if (m.status == EngineBridge.OK) ScaleMeasurement.formatLength(m.lengthUm, m.lengthUUm) else "Measurement unavailable.",
                                    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold), color = colors.text)
                                Text(String.format(Locale.ROOT, "%.1f px · end placement ±%.1f px · calibrated at this zoom and focus. Unvalidated until checked on this phone.", lengthPx, POINT_UNCERTAINTY_PX),
                                    style = MaterialTheme.typography.bodySmall, color = colors.secondaryText)
                            }
                        }
                    }
                }
            }
        }
        if (tool == AnalysisTool.CALIBRATE) {
            Row(Modifier.padding(16.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedButton(
                    onClick = {
                        busy = true
                        note = ""
                        scope.launch {
                            val segment = doubleArrayOf(a.x.toDouble(), a.y.toDouble(), b.x.toDouble(), b.y.toDouble())
                            scale = withContext(Dispatchers.Default) {
                                MeasurementBridge.calibrate(image.pixels, image.width, image.height, segment, target, target * TARGET_RELATIVE_TOLERANCE)
                            }
                            busy = false
                        }
                    },
                    enabled = !busy, shape = RoundedCornerShape(16.dp), modifier = Modifier.weight(1f).heightIn(min = 52.dp),
                ) { Text(if (busy) "Measuring…" else "Measure scale", color = colors.text) }
                val s = scale
                val canSave = s != null && s.status == EngineBridge.OK && geometry?.focusDiopters != null
                Button(
                    onClick = {
                        val g = geometry ?: return@Button
                        val r = scale ?: return@Button
                        scope.launch {
                            val ok = withContext(Dispatchers.IO) {
                                runCatching { calibrations.add(ScaleMeasurement.Calibration(g, r.umPerPx, r.umPerPxU, target, r.graduations, System.currentTimeMillis())) }.isSuccess
                            }
                            note = if (ok) "Calibration saved for this camera, zoom and focus." else "Storage failed. The calibration was not saved."
                            calibrationVersion++
                        }
                    },
                    enabled = canSave, colors = ButtonDefaults.buttonColors(containerColor = accent), shape = RoundedCornerShape(16.dp),
                    modifier = Modifier.weight(1.4f).heightIn(min = 52.dp),
                ) { Text("Save calibration", fontWeight = FontWeight.SemiBold) }
            }
        }
    }
}


/**
 * B22: count resolved objects on the grey working image with the shared engine. Markers show what was counted, what
 * may be touching objects, and what was left out (too small, or cut by the edge). The engine abstains when objects do
 * not separate from the background. Counting is of image regions, not identification (Gate R7-05).
 */
@Composable
fun CountScreen(
    accent: Color,
    image: AnalysisImage,
    geometry: ScaleMeasurement.Geometry?,
    calibrations: CalibrationStore,
    onBack: () -> Unit,
) {
    val colors = LocalBrandColors.current
    val scope = rememberCoroutineScope()
    val bitmap = remember(image) { grayBitmap(image) }
    var polarity by remember { mutableIntStateOf(CountingBridge.POLARITY_AUTO) }
    var count by remember(image) { mutableStateOf<CountingBridge.Count?>(null) }
    var busy by remember { mutableStateOf(false) }
    val applicable = remember(geometry) { geometry?.let { calibrations.applicable(it) } }
    val clumpColor = Color(0xFFF59E0B)

    fun run() {
        busy = true
        scope.launch {
            count = withContext(Dispatchers.Default) { CountingBridge.count(image.pixels, image.width, image.height, polarity) }
            busy = false
        }
    }
    LaunchedEffect(image, polarity) { run() }

    Column(Modifier.fillMaxSize().safeDrawingPadding()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
            RoundIconButton(Glyph.BACK, "Back", true, onBack)
            Text(AnalysisTool.COUNT.title, style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold), color = colors.text,
                modifier = Modifier.weight(1f).padding(start = 8.dp).semantics { heading() })
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            val c = count
            Box(
                Modifier.fillMaxWidth().aspectRatio(image.width.toFloat() / image.height).clip(RoundedCornerShape(16.dp)).background(Color.Black)
                    .border(1.dp, accent.copy(alpha = .5f), RoundedCornerShape(16.dp))
                    .semantics {
                        contentDescription = if (c == null || c.status != EngineBridge.OK) "Grey working image, no count markers"
                        else "Grey working image with ${c.objects.size} markers: rings for counted objects, amber rings for possible touching objects, small grey dots for objects left out"
                    },
            ) {
                Image(bitmap.asImageBitmap(), contentDescription = null, contentScale = ContentScale.FillBounds, modifier = Modifier.fillMaxSize())
                if (c != null && c.status == EngineBridge.OK) {
                    Canvas(Modifier.fillMaxSize()) {
                        val sx = size.width / image.width
                        val sy = size.height / image.height
                        c.objects.forEach { o ->
                            val p = Offset((o.cx * sx).toFloat(), (o.cy * sy).toFloat())
                            val r = (kotlin.math.sqrt(o.areaPx / Math.PI) * sx).toFloat().coerceIn(4f, 60f) + 3f
                            when {
                                o.flags and CountingBridge.COUNTED != 0 -> {
                                    val tint = if (o.flags and CountingBridge.CLUMP != 0) clumpColor else accent
                                    drawCircle(Color.Black.copy(alpha = .6f), r, p, style = Stroke(4f))
                                    drawCircle(tint, r, p, style = Stroke(2f))
                                }
                                else -> drawCircle(Color.Gray.copy(alpha = .9f), 3f, p)
                            }
                        }
                    }
                }
            }
            InstrumentSegments(
                listOf(CountingBridge.POLARITY_AUTO to "Auto", CountingBridge.POLARITY_DARK to "Dark objects", CountingBridge.POLARITY_BRIGHT to "Bright objects"),
                polarity, accent,
            ) { if (!busy) polarity = it }
            GlassPanel(Modifier.fillMaxWidth(), corner = 18.dp) {
                Column(Modifier.padding(14.dp).semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        when {
                            busy || c == null -> "Counting on device…"
                            else -> CountingBridge.summary(c.status, c.countLow, c.countHigh, c.clumps, c.unresolved, c.edge, c.medianAreaPx, applicable?.umPerPx)
                        },
                        style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold), color = colors.text,
                    )
                    if (c != null && c.status == EngineBridge.OK && c.objectsTotal > c.objects.size) {
                        Text("Showing ${c.objects.size} of ${c.objectsTotal} markers.", style = MaterialTheme.typography.bodySmall, color = colors.secondaryText)
                    }
                    if (applicable == null) {
                        Text("Sizes are shown only when a scale calibration applies to this image.", style = MaterialTheme.typography.bodySmall, color = colors.secondaryText)
                    }
                    Text("Counts separated image regions; it does not identify what they are. Not for medical or diagnostic use. Unvalidated until checked on this phone.",
                        style = MaterialTheme.typography.bodySmall, color = colors.secondaryText)
                }
            }
        }
    }
}
