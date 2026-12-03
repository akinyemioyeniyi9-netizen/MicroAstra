package com.microastra.foundation

import android.Manifest
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.SurfaceTexture
import android.view.TextureView
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private enum class StudioControl { ZOOM, CONTRAST, PAN }

/** Debug-only CI hook (set from MainActivity when BuildConfig.DEBUG): shows the camera layout with a placeholder. */
internal object CameraLayoutPreview { @Volatile var enabled = false }

/**
 * Observation-first workspace for the Microscope and Telescope. The viewer dominates; display controls sit directly
 * under it; live camera, integrity and research planning are progressively disclosed below. Restricted camera and
 * scientific features stay restricted: only their presentation changed. Mirrors ios/Sources/InstrumentStudio.swift.
 */
@Composable
fun InstrumentStudio(instrument: Instrument, store: ObservationStore, foreground: Boolean) {
    val context = LocalContext.current
    val colors = LocalBrandColors.current
    val micro = instrument == Instrument.Microscope
    val accent = if (micro) colors.micro else colors.cosmic

    // Source
    var items by remember { mutableStateOf(emptyList<Observation>()) }
    var thumbs by remember { mutableStateOf(emptyMap<String, Bitmap>()) }
    var selected by remember { mutableStateOf<Observation?>(null) }
    var failure by remember { mutableStateOf("") }
    // Display, bounded by the unit-tested MicroscopeDisplay / TelescopeDisplay models.
    var microDisplay by remember { mutableStateOf(MicroscopeDisplay()) }
    var teleDisplay by remember { mutableStateOf(TelescopeDisplay()) }
    var control by remember { mutableStateOf(StudioControl.ZOOM) }
    fun resetDisplay() { microDisplay = MicroscopeDisplay(); teleDisplay = TelescopeDisplay() }
    val scope = rememberCoroutineScope()
    // Listing and JPEG decoding run on the IO dispatcher; only the results touch Compose state.
    fun refresh() {
        selected = null; resetDisplay()
        scope.launch {
            val listed = withContext(Dispatchers.IO) { runCatching { store.list().filter { it.instrument == instrument } } }
            items = listed.getOrDefault(emptyList()); failure = if (listed.isSuccess) "" else "Local observations unavailable."
            val current = items
            thumbs = withContext(Dispatchers.IO) { current.take(24).mapNotNull { item -> observationThumbnail(item, 160)?.let { item.id to it } }.toMap() }
        }
    }
    LaunchedEffect(instrument) { refresh() }
    val bitmap = produceState<Bitmap?>(null, selected?.id) { value = selected?.let { item -> withContext(Dispatchers.IO) { observationThumbnail(item, 1024) } } }.value

    // Live camera (logic unchanged; still gated by CAPTURE_VALIDATION_ENABLED, acknowledgement, permission, foreground)
    var acknowledged by remember { mutableStateOf(false) }
    var permission by remember { mutableStateOf(false) }
    var requested by remember { mutableStateOf(false) }
    var status by remember { mutableStateOf("Camera not started.") }
    var result by remember { mutableStateOf("") }
    var ready by remember { mutableStateOf(false) }
    var opened by remember { mutableStateOf(false) }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        permission = granted; requested = true; opened = granted
        if (!granted) status = "Camera permission denied. You can retry or change permission in system settings."
    }
    val camera = remember(instrument) {
        StandardCamera(context, { message, available -> status = message; ready = available }, { bytes ->
            // fsync-backed save off the main thread; the camera callback only hands over the bytes.
            scope.launch {
                result = withContext(Dispatchers.IO) { runCatching { store.save(instrument, bytes); "Original saved to Laboratory." }.getOrElse { "Storage failed; original was not saved." } }
                refresh()
            }
        })
    }
    DisposableEffect(camera) { onDispose { camera.close() } }
    LaunchedEffect(foreground) { if (!foreground) { camera.close(); ready = false; opened = false; acknowledged = false } }
    val cameraLive = CaptureGate.canOpen(BuildConfig.CAPTURE_VALIDATION_ENABLED, acknowledged, permission, foreground) && opened
    val layoutPreview = CameraLayoutPreview.enabled
    val live = cameraLive || layoutPreview
    // Camera layout (no scrolling, preview and shutter together) whenever a camera is running.
    val cameraMode = layoutPreview || CaptureLayout.mode(active = cameraLive, starting = false) == CaptureLayout.Mode.CAMERA
    fun stopCamera() { camera.close(); opened = false; ready = false }

    val zoom = if (micro) microDisplay.zoom else teleDisplay.zoom
    val viewerHeight = run {
        val cfg = LocalConfiguration.current
        maxOf(280f, minOf(cfg.screenHeightDp * .48f, cfg.screenWidthDp * 1.2f)).dp
    }

    Column(
        Modifier.fillMaxSize().then(if (cameraMode) Modifier.padding(bottom = 8.dp) else Modifier.verticalScroll(rememberScrollState()).padding(bottom = 24.dp)),
        verticalArrangement = Arrangement.spacedBy(if (cameraMode) CaptureLayout.SPACING.dp else 14.dp),
    ) {
        // Solar safety stays above the fold, before anything can be used.
        if (cameraMode) CappedText { SafetyBanner() } else SafetyBanner()
        // Viewer
        val badge = if (layoutPreview) "Layout preview · no camera" else if (live) "Live camera" else if (selected == null) "Synthetic practice target" else "Local original · display only"
        val description = if (layoutPreview) "Camera layout preview. No camera is running." else if (live) "Live standard camera preview" else if (selected == null) {
            if (micro) "Synthetic resolution practice target, not a microscopic specimen" else "Synthetic star-pattern practice target, not a real distant observation"
        } else if (micro) "Local microscope original, display preview" else "Saved telescope original preview"
        ObservationViewport(
            instrument, badge, synthetic = selected == null, live = live,
            zoom = zoom, panX = if (micro) 0f else teleDisplay.x, panY = if (micro) 0f else teleDisplay.y,
            allowPan = !micro, description = description,
            onTransform = { z, x, y ->
                if (micro) microDisplay = microDisplay.zoomBy(z - microDisplay.zoom)
                else { val zoomed = teleDisplay.zoomBy(z - teleDisplay.zoom); teleDisplay = zoomed.pan(x - zoomed.x, y - zoomed.y) }
            },
            modifier = if (cameraMode) Modifier.weight(1f).heightIn(min = CaptureLayout.MINIMUM_PREVIEW.dp) else Modifier.height(viewerHeight),
        ) {
            if (layoutPreview) {
                CameraLayoutPlaceholder()
            } else if (live) {
                AndroidView(factory = { ctx ->
                    TextureView(ctx).apply {
                        surfaceTextureListener = object : TextureView.SurfaceTextureListener {
                            override fun onSurfaceTextureAvailable(t: SurfaceTexture, w: Int, h: Int) { camera.open(this@apply) }
                            override fun onSurfaceTextureSizeChanged(t: SurfaceTexture, w: Int, h: Int) {}
                            override fun onSurfaceTextureDestroyed(t: SurfaceTexture): Boolean { camera.close(); ready = false; return true }
                            override fun onSurfaceTextureUpdated(t: SurfaceTexture) {}
                        }
                    }
                }, modifier = Modifier.fillMaxSize())
            } else if (selected == null) {
                if (micro) MicroscopePracticeTarget(microDisplay.contrast) else TelescopePracticeTarget()
            } else if (bitmap != null) {
                val c = if (micro) microDisplay.contrast else 1f
                val o = 128f * (1f - c)
                val matrix = ColorMatrix(floatArrayOf(c, 0f, 0f, 0f, o, 0f, c, 0f, 0f, o, 0f, 0f, c, 0f, o, 0f, 0f, 0f, 1f, 0f))
                Image(bitmap.asImageBitmap(), contentDescription = null, modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Fit, colorFilter = ColorFilter.colorMatrix(matrix))
            } else {
                Text("Original cannot be displayed.", color = androidx.compose.ui.graphics.Color.White.copy(alpha = .8f), style = MaterialTheme.typography.bodySmall)
            }
        }

        if (cameraMode) {
            CappedText {
                CaptureBar(
                    accent = accent,
                    canStop = cameraLive,
                    canCapture = ready && opened && foreground && acknowledged && permission && BuildConfig.CAPTURE_VALIDATION_ENABLED,
                    status = if (layoutPreview) "Layout preview" else result.ifEmpty { if (ready) "Ready" else status },
                    onStop = { stopCamera(); result = "" },
                    onCapture = { camera.capture() },
                )
            }
            return@Column
        }

        // Source strip
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                SectionLabel("Source", Modifier.weight(1f))
                RoundIconButton(Glyph.REFRESH, "Refresh local originals") { refresh() }
            }
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                SourceTile("Practice", "Synthetic", selected == null, accent, if (micro) "Use synthetic practice pattern" else "Use synthetic practice target", null) { selected = null; resetDisplay() }
                items.forEachIndexed { index, item ->
                    SourceTile("Original ${index + 1}", InstrumentFormat.date(item.createdMillis), selected?.id == item.id, accent,
                        "Local ${instrument.name.lowercase(Locale.ROOT)} original ${index + 1}", thumbs[item.id]) { selected = item; resetDisplay() }
                }
            }
            if (failure.isNotEmpty()) Text(failure, style = MaterialTheme.typography.bodySmall, color = colors.secondaryText)
            else if (items.isEmpty()) Text("No saved ${instrument.name.lowercase(Locale.ROOT)} originals yet. Captures appear here and in Laboratory.", style = MaterialTheme.typography.bodySmall, color = colors.secondaryText)
        }

        // Control deck
        GlassPanel(Modifier.fillMaxWidth().alpha(if (live) .5f else 1f), corner = 20.dp) {
            Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Box(Modifier.weight(1f)) {
                        InstrumentSegments(
                            if (micro) listOf(StudioControl.ZOOM to "Zoom", StudioControl.CONTRAST to "Contrast") else listOf(StudioControl.ZOOM to "Zoom", StudioControl.PAN to "Pan"),
                            control, accent,
                        ) { if (!live) control = it }
                    }
                    RoundIconButton(Glyph.RESET, "Reset display", enabled = !live) { resetDisplay() }
                }
                when (control) {
                    StudioControl.ZOOM -> InstrumentDial("Display zoom", zoom, 1f..4f, .25f, accent, InstrumentFormat::zoom) { z ->
                        if (!live) { if (micro) microDisplay = microDisplay.zoomBy(z - microDisplay.zoom) else teleDisplay = teleDisplay.zoomBy(z - teleDisplay.zoom) }
                    }
                    StudioControl.CONTRAST -> InstrumentDial("Display contrast", microDisplay.contrast, .75f..1.25f, .0625f, accent, InstrumentFormat::percent) { c ->
                        if (!live) microDisplay = microDisplay.contrastBy(c - microDisplay.contrast)
                    }
                    StudioControl.PAN -> PanPad(teleDisplay, enabled = !live) { teleDisplay = it }
                }
                Text(
                    if (micro) "Display zoom and contrast do not improve optical resolution. Originals are never modified."
                    else "Digital display zoom cannot add optical detail. Pan moves the display, not the camera.",
                    style = MaterialTheme.typography.bodySmall, color = colors.secondaryText,
                )
            }
        }

        // Live camera
        GlassPanel(Modifier.fillMaxWidth(), corner = 20.dp) {
            Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Box(Modifier.size(36.dp).clip(CircleShape).background(accent.copy(alpha = .12f)), contentAlignment = Alignment.Center) { GlyphIcon(Glyph.LOCK, accent, size = 16.dp) }
                    Column(Modifier.weight(1f)) {
                        Text("Live camera", style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold), color = colors.text)
                        Text(if (BuildConfig.CAPTURE_VALIDATION_ENABLED) status else "Restricted pending device and governance validation.", style = MaterialTheme.typography.bodySmall, color = colors.secondaryText, maxLines = 2)
                    }
                    StatusChip(if (live) "On" else if (BuildConfig.CAPTURE_VALIDATION_ENABLED) "Off" else "Locked", if (live) (if (micro) ChipTone.MICRO else ChipTone.COSMIC) else ChipTone.RESTRICTED)
                }
                Row(Modifier.fillMaxWidth().clickable(role = Role.Checkbox) { val v = !acknowledged; acknowledged = v; if (!v) { opened = false; camera.close(); ready = false } }.heightIn(min = 48.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Text("I will use this camera only for safe, non-solar observation.", style = MaterialTheme.typography.bodyMedium, color = colors.text, modifier = Modifier.weight(1f))
                    Switch(checked = acknowledged, onCheckedChange = { acknowledged = it; if (!it) { opened = false; camera.close(); ready = false } },
                        colors = SwitchDefaults.colors(checkedTrackColor = accent))
                }
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (live) {
                        OutlinedButton(onClick = { stopCamera() }, modifier = Modifier.weight(1f).heightIn(min = 48.dp)) { Text("Stop") }
                    } else {
                        OutlinedButton(
                            enabled = BuildConfig.CAPTURE_VALIDATION_ENABLED && acknowledged && foreground && !opened,
                            onClick = {
                                if (context.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) { permission = true; opened = true }
                                else launcher.launch(Manifest.permission.CAMERA)
                            },
                            modifier = Modifier.weight(1f).heightIn(min = 48.dp),
                        ) { Text(if (requested && !permission) "Retry permission" else "Start camera") }
                    }
                    Button(
                        onClick = { camera.capture() },
                        enabled = ready && opened && foreground && acknowledged && permission && BuildConfig.CAPTURE_VALIDATION_ENABLED,
                        colors = ButtonDefaults.buttonColors(containerColor = accent),
                        modifier = Modifier.weight(1f).heightIn(min = 48.dp),
                    ) { Text("Capture original") }
                }
                if (result.isNotEmpty()) Text(result, style = MaterialTheme.typography.bodyMedium, color = colors.text)
                Text("Camera permission is used only to preview and capture a standard photo. Originals stay on this device until you delete them.", style = MaterialTheme.typography.bodySmall, color = colors.secondaryText)
            }
        }

        // Details (progressive disclosure)
        DetailCard("Scientific integrity", Glyph.LOCK, if (selected == null) "Practice target · not an observation" else "Local original · provenance unverified") {
            ScientificIntegrityPanel(store, selected)
        }
        if (micro) {
            DetailCard("Microscopy research planning", Glyph.GRID, "Notes and evidence checklist · analysis restricted") {
                AdvancedMicroscopyPanel(selected?.id, bitmap != null)
            }
            DetailCard("Observation guide", Glyph.ARROW_OUT, "Preparing a safe close-up observation") {
                Text("Choose a stationary fibre on a clean flat surface, or observe a small insect without trapping, harming or disturbing it. Use diffuse ambient light. Do not use lasers, the Sun or intense lights.")
                Text("Live coarse and fine focus, illumination, capture and video recording are restricted pending native hardware and safety validation. No optical performance is asserted.", color = colors.secondaryText)
            }
        } else {
            var planning by remember { mutableStateOf(false) }
            DetailCard("Capture planning", Glyph.GEAR, "Lens, focus and exposure inventory · offline only") {
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text("I am planning only safe, non-solar terrestrial observations.", modifier = Modifier.weight(1f))
                    Switch(checked = planning, onCheckedChange = { planning = it }, colors = SwitchDefaults.colors(checkedTrackColor = accent))
                }
                if (TelescopeSafety.eligibleForPlanning(TelescopeTarget.TERRESTRIAL, planning)) {
                    Text("Reported capabilities are not validated; focus values are not measured distances.", color = colors.secondaryText)
                    AdvancedControlsView()
                }
            }
            DetailCard("Astronomy research planner", Glyph.ARROW_OUT, "Offline planning · no sky map or live capture", accent = colors.cosmic) {
                AstronomyPlanningPanel()
            }
            DetailCard("Observation guide", Glyph.ARROW_OUT, "Preparing a safe terrestrial observation") {
                Text("Use a stationary distant object in diffuse daylight, keep away from the Sun, respect privacy and use a stable support if you already have one. No stabilisation performance is established.")
                Text("Live lens switching, manual distant focus, exposure execution, stabilisation and capture are restricted.", color = colors.secondaryText)
                OutlinedButton(onClick = {}, enabled = TelescopeSafety.liveAvailable(), modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) { Text("Live telescope restricted") }
            }
        }
    }
}

@Composable
private fun SourceTile(title: String, subtitle: String, on: Boolean, accent: androidx.compose.ui.graphics.Color, label: String, thumb: Bitmap?, onClick: () -> Unit) {
    val colors = LocalBrandColors.current
    val interaction = remember { MutableInteractionSource() }
    val shape = RoundedCornerShape(14.dp)
    Row(
        Modifier.pressScale(interaction).clip(shape).background(if (colors.dark) colors.elevated else colors.surface)
            .border(if (on) 1.5.dp else 1.dp, if (on) accent else colors.hairline, shape)
            .clickable(interaction, androidx.compose.material3.ripple(), role = Role.Button, onClick = onClick)
            .heightIn(min = 52.dp).padding(start = 6.dp, end = 12.dp, top = 6.dp, bottom = 6.dp)
            .semantics(mergeDescendants = true) { contentDescription = label; selected = on },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(Modifier.size(40.dp).clip(RoundedCornerShape(10.dp)).background(if (colors.dark) colors.background else colors.hairline.copy(alpha = .4f)), contentAlignment = Alignment.Center) {
            if (thumb != null) Image(thumb.asImageBitmap(), contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
            else GlyphIcon(Glyph.GRID, colors.secondaryText, size = 18.dp)
        }
        Column {
            Text(title, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = colors.text)
            Text(subtitle, fontSize = 11.sp, color = colors.secondaryText, maxLines = 1)
        }
    }
}

@Composable
private fun PanPad(display: TelescopeDisplay, enabled: Boolean, onChange: (TelescopeDisplay) -> Unit) {
    val colors = LocalBrandColors.current
    val b = TelescopeDisplay.limit(display.zoom)
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            RoundIconButton(Glyph.UP, "Pan up", enabled && display.y < b) { onChange(display.pan(0f, .125f)) }
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                RoundIconButton(Glyph.LEFT, "Pan left", enabled && display.x < b) { onChange(display.pan(.125f, 0f)) }
                Box(Modifier.size(48.dp), contentAlignment = Alignment.Center) { Box(Modifier.size(12.dp).clip(CircleShape).background(colors.cosmic.copy(alpha = .25f))) }
                RoundIconButton(Glyph.RIGHT, "Pan right", enabled && display.x > -b) { onChange(display.pan(-.125f, 0f)) }
            }
            RoundIconButton(Glyph.DOWN, "Pan down", enabled && display.y > -b) { onChange(display.pan(0f, -.125f)) }
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(if (display.zoom > 1f) "Drag the viewer or use the pad." else "Zoom in to pan the display.", style = MaterialTheme.typography.bodyMedium, color = colors.text)
            Text(String.format(Locale.ROOT, "Offset %+.2f, %+.2f", -display.x + 0f, display.y + 0f), fontFamily = FontFamily.Monospace, fontSize = 12.sp, color = colors.secondaryText)
        }
    }
}

/** Caps text growth at 1.5x so the camera layout keeps its shape at the largest font sizes. */
@Composable
private fun CappedText(content: @Composable () -> Unit) {
    val d = androidx.compose.ui.platform.LocalDensity.current
    CompositionLocalProvider(androidx.compose.ui.platform.LocalDensity provides androidx.compose.ui.unit.Density(d.density, minOf(d.fontScale, 1.5f)), content = content)
}

/** Stop, shutter and latest result in one fixed bar under the live preview. Mirrors iOS captureBar. */
@Composable
private fun CaptureBar(accent: androidx.compose.ui.graphics.Color, canStop: Boolean, canCapture: Boolean, status: String, onStop: () -> Unit, onCapture: () -> Unit) {
    val colors = LocalBrandColors.current
    Row(Modifier.fillMaxWidth().height(CaptureLayout.BAR.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        OutlinedButton(onClick = onStop, enabled = canStop, modifier = Modifier.weight(1f).heightIn(min = 48.dp)) {
            GlyphIcon(Glyph.STOP, if (canStop) accent else colors.secondaryText, size = 14.dp)
            Spacer(Modifier.width(6.dp))
            Text("Stop", color = if (canStop) colors.text else colors.secondaryText)
        }
        ShutterButton(accent, canCapture, onCapture)
        Text(status, style = MaterialTheme.typography.bodySmall, color = colors.secondaryText, maxLines = 2, modifier = Modifier.weight(1f).semantics { contentDescription = "Camera status: $status" })
    }
}
