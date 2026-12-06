package com.microastra.foundation

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.hardware.GeomagneticField
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.LocationManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlin.math.roundToInt

/**
 * B25 Sky screen (Telescope): what is up now from the person's location, computed on the phone by the shared engine,
 * and an optional "what is the phone pointing at" check using the rotation-vector sensor. The location is typed or
 * read once from coarse location, rounded to 0.1° and kept on this phone. Mirrors ios/Sources/SkyScreen.swift.
 */
@Composable
fun SkyScreen(accent: Color, onBack: () -> Unit) {
    val context = LocalContext.current
    val colors = LocalBrandColors.current
    val prefs = remember { context.getSharedPreferences("sky", Context.MODE_PRIVATE) }
    var place by remember { mutableStateOf(SkyLocation.parse(prefs.getString("place", "") ?: "")) }
    var entry by remember { mutableStateOf("") }
    var note by remember { mutableStateOf("") }
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) { while (true) { delay(30_000); now = System.currentTimeMillis() } }

    fun setPlace(p: SkyLocation.Place?) {
        if (p == null) { note = "Type latitude and longitude in decimal degrees, for example 51.5, -0.1."; return }
        place = p
        note = ""
        prefs.edit().putString("place", p.stored()).apply()
    }
    val locationLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (!granted) { note = "Location permission was not granted. Type your location instead."; return@rememberLauncherForActivityResult }
        val fix = lastKnownCoarse(context)
        if (fix == null) note = "This phone has no recent location. Type it instead." else setPlace(fix)
    }

    val p = place
    val sky = produceState<SkyBridge.ObjectsResult?>(null, p, now) {
        value = if (p == null) null else withContext(Dispatchers.Default) { SkyBridge.objects(now / 1000.0, p.latitudeDeg, p.longitudeDeg, -90.0, 4.0) }
    }.value
    val sun = sky?.objects?.firstOrNull { it.kind == SkyBridge.SUN } ?: p?.let { SkyBridge.body(SkyBridge.SUN, now / 1000.0, it.latitudeDeg, it.longitudeDeg).body }
    val up = sky?.objects?.filter { it.altitudeDeg >= 0 && it.kind != SkyBridge.SUN }.orEmpty()

    // Pointing (sensor) state.
    var pointing by remember { mutableStateOf(false) }
    var direction by remember { mutableStateOf<SkyPointing.Direction?>(null) }
    var accuracyDeg by remember { mutableDoubleStateOf(-1.0) }
    var identification by remember { mutableStateOf("") }
    if (pointing && p != null) {
        DisposableEffect(p) {
            val manager = context.getSystemService(SensorManager::class.java)
            val sensor = manager?.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
            val declination = GeomagneticField(p.latitudeDeg.toFloat(), p.longitudeDeg.toFloat(), 0f, System.currentTimeMillis()).declination.toDouble()
            val matrix = FloatArray(9)
            var status = SensorManager.SENSOR_STATUS_UNRELIABLE
            val listener = object : SensorEventListener {
                override fun onSensorChanged(event: SensorEvent) {
                    SensorManager.getRotationMatrixFromVector(matrix, event.values)
                    direction = SkyPointing.fromAndroid(DoubleArray(9) { matrix[it].toDouble() }, declination)
                    val reported = if (event.values.size > 4 && event.values[4] > 0) Math.toDegrees(event.values[4].toDouble()) else -1.0
                    accuracyDeg = if (reported >= 0) reported else SkyPointing.androidAccuracyDeg(status)
                }

                override fun onAccuracyChanged(s: Sensor?, a: Int) { status = a }
            }
            if (sensor == null) identification = "This phone has no orientation sensor, so pointing cannot be checked."
            else manager?.registerListener(listener, sensor, SensorManager.SENSOR_DELAY_UI)
            onDispose { manager?.unregisterListener(listener) }
        }
        LaunchedEffect(p) {
            while (true) {
                val d = direction
                val radius = SkyPointing.radius(accuracyDeg)
                identification = when {
                    d == null -> identification.ifEmpty { "Waiting for the orientation sensor…" }
                    radius == null -> SkyText.COMPASS_UNRELIABLE
                    else -> withContext(Dispatchers.Default) {
                        SkyBridge.message(SkyBridge.identify(System.currentTimeMillis() / 1000.0, p.latitudeDeg, p.longitudeDeg, d.azimuthDeg, d.altitudeDeg, radius), radius)
                    }
                }
                delay(500)
            }
        }
    }

    Column(Modifier.fillMaxSize().safeDrawingPadding()) {
        FlowTopBar("Sky now", onBack) { StatusChip("Offline", glyph = Glyph.SHIELD) }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            CompactSafetyLine()
            GlassPanel(Modifier.fillMaxWidth(), corner = 18.dp) {
                Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Your location", style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold), color = colors.text)
                    Text(p?.let { "${it.text()} · kept on this phone, rounded to about 11 km" } ?: "Not set. Positions need your approximate location.",
                        style = MaterialTheme.typography.bodySmall, color = colors.secondaryText)
                    OutlinedTextField(value = entry, onValueChange = { entry = it.take(40) }, label = { Text("Latitude, longitude") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedButton(onClick = { setPlace(SkyLocation.parse(entry)) }, modifier = Modifier.weight(1f).heightIn(min = 48.dp)) { Text("Use typed") }
                        OutlinedButton(onClick = {
                            if (context.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED) {
                                val fix = lastKnownCoarse(context)
                                if (fix == null) note = "This phone has no recent location. Type it instead." else setPlace(fix)
                            } else locationLauncher.launch(Manifest.permission.ACCESS_COARSE_LOCATION)
                        }, modifier = Modifier.weight(1f).heightIn(min = 48.dp)) { Text("Use my location") }
                    }
                    if (note.isNotEmpty()) Text(note, style = MaterialTheme.typography.bodySmall, color = colors.text, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
                }
            }
            if (p != null && sky != null) {
                if (sun != null && sun.altitudeDeg > -6) {
                    Text(if (sun.altitudeDeg >= 0) "The Sun is up (${SkyText.position(sun.azimuthDeg, sun.altitudeDeg)}). Never point the phone at it." else "Twilight: the Sun is just below the horizon. Stars will be hard to see.",
                        style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold), color = cautionColor(colors.dark))
                }
                SkyMap(up, sun, if (pointing) direction else null, if (pointing) SkyPointing.radius(accuracyDeg) else null, accent)
                Text("Looking up: north at the top, east on the left. Dots are stars to magnitude 4; brighter stars are larger. ${InstrumentFormat.date(now)}.",
                    style = MaterialTheme.typography.bodySmall, color = colors.secondaryText)
                GlassPanel(Modifier.fillMaxWidth(), corner = 18.dp) {
                    Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text("What is the phone pointing at?", style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold), color = colors.text)
                        Button(onClick = { pointing = !pointing; identification = ""; direction = null },
                            colors = ButtonDefaults.buttonColors(containerColor = accent), shape = RoundedCornerShape(14.dp), modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                            Text(if (pointing) "Stop" else "Point the back of the phone at the sky")
                        }
                        if (pointing) {
                            direction?.let { Text("Phone points ${SkyText.position(it.azimuthDeg, it.altitudeDeg)}", style = MaterialTheme.typography.bodySmall, color = colors.secondaryText) }
                            Text(identification, style = MaterialTheme.typography.bodyMedium, color = colors.text, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
                        }
                    }
                }
                SectionLabel("Up now", Modifier.padding(start = 4.dp, top = 4.dp))
                GlassPanel(Modifier.fillMaxWidth(), corner = 18.dp) {
                    Column(Modifier.padding(vertical = 6.dp)) {
                        val listed = up.filter { it.kind != SkyBridge.STAR } + up.filter { it.kind == SkyBridge.STAR }.take(10)
                        if (listed.isEmpty()) Text("Nothing bright is above the horizon.", style = MaterialTheme.typography.bodyMedium, color = colors.secondaryText, modifier = Modifier.padding(14.dp))
                        listed.forEachIndexed { i, o ->
                            if (i > 0) Hairline()
                            Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 8.dp).semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f)) {
                                    Text(o.name, style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium), color = colors.text)
                                    Text(SkyText.position(o.azimuthDeg, o.altitudeDeg), style = MaterialTheme.typography.bodySmall, color = colors.secondaryText)
                                }
                                Text(SkyText.magnitude(o.magnitude), style = MaterialTheme.typography.bodySmall, color = colors.secondaryText)
                            }
                        }
                    }
                }
            }
            Text(SkyText.LIMITATIONS, style = MaterialTheme.typography.bodySmall, color = colors.secondaryText, modifier = Modifier.padding(bottom = 16.dp))
        }
    }
}

/** Most recent coarse fix any provider already holds, rounded to 0.1°; no new location request is made. */
private fun lastKnownCoarse(context: Context): SkyLocation.Place? = runCatching {
    val manager = context.getSystemService(LocationManager::class.java) ?: return null
    if (context.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) != PackageManager.PERMISSION_GRANTED) return null
    @Suppress("MissingPermission")
    val fixes = manager.getProviders(true).mapNotNull { manager.getLastKnownLocation(it) }
    fixes.maxByOrNull { it.time }?.let { SkyLocation.place(it.latitude, it.longitude) }
}.getOrNull()

/** Polar map of what is up; labels for the Moon, planets and the brightest stars. */
@Composable
private fun SkyMap(up: List<SkyBridge.SkyObject>, sun: SkyBridge.SkyObject?, pointing: SkyPointing.Direction?, radiusDeg: Double?, accent: Color) {
    val colors = LocalBrandColors.current
    val star = Color(0xFFF3F5FF)
    val sunColor = cautionColor(colors.dark)
    BoxWithConstraints(
        Modifier.fillMaxWidth().aspectRatio(1f).semantics { contentDescription = "Sky map with ${up.size} objects above the horizon" },
    ) {
        val sizePx = with(LocalDensity.current) { maxWidth.toPx() }
        Canvas(Modifier.fillMaxSize()) {
            val c = Offset(size.width / 2, size.height / 2)
            val r = size.minDimension / 2 * 0.92f
            drawCircle(Color(0xFF0B1020), r, c)
            for (alt in listOf(30.0, 60.0)) drawCircle(Color.White.copy(alpha = .12f), r * ((90 - alt) / 90).toFloat(), c, style = Stroke(1.5f))
            drawCircle(accent.copy(alpha = .6f), r, c, style = Stroke(2f))
            fun at(az: Double, alt: Double) = SkyMapProjection.project(az, alt)?.let { (x, y) -> Offset(c.x + (x * r).toFloat(), c.y + (y * r).toFloat()) }
            for (o in up.asReversed()) {
                val pos = at(o.azimuthDeg, o.altitudeDeg) ?: continue
                val radius = (SkyMapProjection.dot(o.magnitude) * r).toFloat()
                when (o.kind) {
                    SkyBridge.STAR -> drawCircle(star, radius, pos)
                    SkyBridge.MOON -> drawCircle(Color(0xFFE8E2C8), r * 0.04f, pos)
                    else -> drawCircle(Color(0xFFFFC870), radius.coerceAtLeast(r * 0.018f), pos)
                }
            }
            sun?.let { s -> at(s.azimuthDeg, s.altitudeDeg)?.let { drawCircle(sunColor, r * 0.05f, it, style = Stroke(4f)) } }
            if (pointing != null) at(pointing.azimuthDeg, pointing.altitudeDeg.coerceAtLeast(0.0))?.let {
                drawCircle(accent, ((radiusDeg ?: 10.0) / 90 * r).toFloat(), it, style = Stroke(3f))
            }
        }
        val r = sizePx / 2 * 0.92f
        val density = LocalDensity.current
        @Composable
        fun label(text: String, x: Double, y: Double, color: Color) {
            Text(text, color = color, fontSize = 11.sp, fontWeight = FontWeight.SemiBold,
                modifier = Modifier.offset { IntOffset((sizePx / 2 + x * r).roundToInt() + with(density) { 6.dp.roundToPx() }, (sizePx / 2 + y * r).roundToInt() - with(density) { 7.dp.roundToPx() }) })
        }
        label("N", -0.03, -1.07, Color.White)
        label("S", -0.03, 0.98, Color.White)
        label("E", -1.07, -0.03, Color.White)
        label("W", 0.98, -0.03, Color.White)
        up.filter { it.kind != SkyBridge.STAR || it.magnitude < 1.0 }.forEach { o ->
            SkyMapProjection.project(o.azimuthDeg, o.altitudeDeg)?.let { (x, y) -> label(o.name, x, y, if (o.kind == SkyBridge.STAR) Color.White.copy(alpha = .8f) else Color(0xFFFFD58A)) }
        }
        sun?.let { s -> SkyMapProjection.project(s.azimuthDeg, s.altitudeDeg)?.let { (x, y) -> label("Sun", x, y, sunColor) } }
    }
}
