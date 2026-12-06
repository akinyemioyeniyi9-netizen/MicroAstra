package com.microastra.foundation

import android.Manifest
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.SurfaceTexture
import android.util.Size
import android.view.Surface
import android.view.TextureView
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Debug-only CI hooks, set from MainActivity when BuildConfig.DEBUG. [cameraLayout] renders the camera screen with a
 * labelled placeholder and never opens a camera; [stage] opens a flow stage directly for screenshots.
 */
internal object PreviewHooks {
    @Volatile var cameraLayout = false

    @Volatile var stage: String? = null
}

private enum class Stage { MODE, CAMERA, RESULT, ANALYSE, SKY }

/**
 * Microscope and Telescope flow, following the design mock-ups: mode screen, Sun safety check (Telescope, every
 * session), live camera with preview and shutter on one screen, then the stacked result to save or discard.
 * Mirrors ios/Sources/CaptureFlow.swift.
 */
@Composable
fun InstrumentFlow(instrument: Instrument, store: ObservationStore, foreground: Boolean, onExit: () -> Unit, openLaboratory: () -> Unit) {
    val context = LocalContext.current
    val colors = LocalBrandColors.current
    val accent = if (instrument == Instrument.Microscope) colors.micro else colors.cosmic
    val hook = PreviewHooks.stage
    var stage by remember(instrument) {
        mutableStateOf(
            when {
                hook == "Camera" || PreviewHooks.cameraLayout -> Stage.CAMERA
                hook == "Result" -> Stage.RESULT
                else -> Stage.MODE
            },
        )
    }
    var mode by remember { mutableStateOf(CaptureMode.STACK) }
    var sunSheet by remember { mutableStateOf(hook == "SunSafety" && instrument == Instrument.Telescope) }
    var sunConfirmed by remember { mutableStateOf(false) }
    var permissionNote by remember { mutableStateOf("") }
    var outcome by remember { mutableStateOf<ResultProcessor.Outcome?>(null) }
    var processing by remember { mutableStateOf(if (hook == "Result") "Aligning and stacking on device" else "") }
    var saved by remember { mutableStateOf<Observation?>(null) }
    var saveError by remember { mutableStateOf("") }
    var tool by remember { mutableStateOf(AnalysisTool.MEASURE) }
    val calibrations = remember { CalibrationStore(java.io.File(context.filesDir, "calibrations.json")) }
    val scope = rememberCoroutineScope()

    fun permitted() = context.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) { permissionNote = ""; stage = Stage.CAMERA }
        else permissionNote = "Camera permission was not granted. You can allow it in system settings and try again."
    }
    fun startCamera() {
        if (!CameraStartGate.canStart(instrument, sunConfirmed, BuildConfig.CAPTURE_VALIDATION_ENABLED, true, foreground)) {
            permissionNote = if (!BuildConfig.CAPTURE_VALIDATION_ENABLED) "The camera is off in this build." else ""
            return
        }
        if (permitted()) stage = Stage.CAMERA else launcher.launch(Manifest.permission.CAMERA)
    }
    // The Sun check is per camera session: leaving the camera needs a new confirmation next time.
    LaunchedEffect(stage) { if (stage == Stage.MODE) sunConfirmed = false }
    LaunchedEffect(foreground) { if (!foreground && stage == Stage.CAMERA) stage = Stage.MODE }

    // Debug-only result preview: the real engine runs on a labelled synthetic pattern. Never saved.
    LaunchedEffect(hook) {
        if (hook == "Result") {
            outcome = withContext(Dispatchers.Default) { SyntheticPreview.outcome(instrument) }
            processing = ""
        }
    }

    BackHandler(stage != Stage.MODE || sunSheet) {
        when {
            sunSheet -> sunSheet = false
            stage == Stage.ANALYSE -> stage = Stage.RESULT
            stage == Stage.RESULT -> { outcome = null; saved = null; stage = if (hook == "Result") Stage.MODE else Stage.CAMERA }
            else -> stage = Stage.MODE
        }
    }

    Box(Modifier.fillMaxSize()) {
        when (stage) {
            Stage.SKY -> SkyScreen(accent, onBack = { stage = Stage.MODE })
            Stage.MODE -> ModeScreen(instrument, accent, mode, { mode = it }, permissionNote, onBack = onExit, openSky = { stage = Stage.SKY }) {
                if (CameraStartGate.needsSunCheck(instrument)) sunSheet = true else startCamera()
            }
            Stage.CAMERA -> CameraScreen(instrument, accent, mode, { mode = it }, foreground, onBack = { stage = Stage.MODE }, openLaboratory = openLaboratory, store = store) { frames, lens, geometry ->
                val now = System.currentTimeMillis()
                val captureMode = mode
                outcome = null; saved = null; saveError = ""
                processing = "Preparing frames"
                stage = Stage.RESULT
                scope.launch {
                    val result = withContext(Dispatchers.Default) {
                        runCatching { ResultProcessor.process(instrument, captureMode, lens, frames, now, geometry) { p -> scope.launch { processing = p } } }.getOrNull()
                    }
                    outcome = result
                    processing = ""
                    if (result == null) saveError = "Processing failed. Nothing was saved."
                }
            }
            Stage.RESULT -> ResultScreen(
                instrument, accent, outcome, processing, saved, saveError,
                synthetic = hook == "Result",
                onBack = { outcome = null; saved = null; stage = if (hook == "Result") Stage.MODE else Stage.CAMERA },
                onDiscard = { outcome = null; saved = null; stage = Stage.CAMERA },
                onSave = {
                    val o = outcome ?: return@ResultScreen
                    scope.launch {
                        val result = withContext(Dispatchers.IO) {
                            runCatching { store.saveResult(o.instrument, o.originals, o.resultPng, Provenance.json(o.provenance), o.provenance.createdMillis) }
                        }
                        saved = result.getOrNull()
                        saveError = if (result.isSuccess) "" else "Storage failed. Nothing was saved."
                    }
                },
                openLaboratory = openLaboratory,
                captureAgain = { outcome = null; saved = null; stage = Stage.CAMERA },
                analyse = { t -> tool = t; stage = Stage.ANALYSE },
            )
            Stage.ANALYSE -> {
                val o = outcome
                val image = o?.analysis
                if (image == null) LaunchedEffect(Unit) { stage = Stage.RESULT }
                else if (tool == AnalysisTool.COUNT) CountScreen(accent, image, o.geometry, calibrations, onBack = { stage = Stage.RESULT })
                else AnalysisScreen(tool, accent, image, o.geometry, calibrations, onBack = { stage = Stage.RESULT }, intrinsics = o.intrinsics)
            }
        }
        if (sunSheet) SunSafetySheet(onCancel = { sunSheet = false }) {
            sunSheet = false
            sunConfirmed = true
            startCamera()
        }
    }
}

// MARK: Shared chrome

@Composable
internal fun FlowTopBar(title: String, onBack: () -> Unit, trailing: @Composable () -> Unit) {
    val colors = LocalBrandColors.current
    Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(
            Modifier.size(48.dp).clip(CircleShape).clickable(role = Role.Button, onClickLabel = "Back", onClick = onBack).semantics { contentDescription = "Back" },
            contentAlignment = Alignment.Center,
        ) { GlyphIcon(Glyph.BACK, colors.text, size = 20.dp) }
        Text(title, style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold), color = colors.text, textAlign = TextAlign.Center,
            modifier = Modifier.weight(1f).semantics { heading() })
        Box(Modifier.widthIn(min = 48.dp), contentAlignment = Alignment.CenterEnd) { trailing() }
    }
}

@Composable
internal fun CompactSafetyLine() {
    val dark = LocalBrandColors.current.dark
    val fg = cautionColor(dark)
    val shape = RoundedCornerShape(12.dp)
    Row(
        Modifier.fillMaxWidth().clip(shape).background(fg.copy(alpha = if (dark) .16f else .10f)).border(1.dp, fg.copy(alpha = .45f), shape)
            .padding(horizontal = 12.dp, vertical = 8.dp).semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        GlyphIcon(Glyph.WARNING, fg, size = 16.dp)
        Text("Never point the camera at the Sun. Solar viewing is excluded.", style = MaterialTheme.typography.bodySmall.copy(fontWeight = FontWeight.Medium),
            color = if (dark) Color(0xFFFDF3C7) else Color(0xFF3D2200))
    }
}

@Composable
private fun IconTile(glyph: Glyph, accent: Color, size: Int = 36) {
    Box(Modifier.size(size.dp).clip(RoundedCornerShape((size / 3).dp)).background(accent.copy(alpha = .14f)), contentAlignment = Alignment.Center) {
        GlyphIcon(glyph, accent, size = (size * .55f).dp)
    }
}

@Composable
private fun InfoRow(glyph: Glyph?, accent: Color, title: String, detail: String?, value: String? = null, onClick: (() -> Unit)? = null, trailing: (@Composable () -> Unit)? = null) {
    val colors = LocalBrandColors.current
    Row(
        Modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable(role = Role.Button, onClick = onClick) else Modifier)
            .heightIn(min = 52.dp).padding(horizontal = 14.dp, vertical = 10.dp).semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (glyph != null) IconTile(glyph, accent, 34)
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium), color = colors.text)
            if (detail != null) Text(detail, style = MaterialTheme.typography.bodySmall, color = colors.secondaryText)
        }
        if (value != null) Text(value, style = MaterialTheme.typography.bodyMedium, color = colors.secondaryText)
        if (trailing != null) trailing()
        if (onClick != null) GlyphIcon(Glyph.RIGHT, colors.secondaryText, size = 12.dp)
    }
}

@Composable
internal fun Hairline() = Box(Modifier.fillMaxWidth().height(1.dp).background(LocalBrandColors.current.hairline))

/** Overlay label drawn on the preview; always dark with white text so it reads over any image. */
@Composable
private fun PreviewLabel(text: String, modifier: Modifier = Modifier) {
    Text(text, color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, letterSpacing = .5.sp, maxLines = 1,
        modifier = modifier.clip(RoundedCornerShape(8.dp)).background(Color.Black.copy(alpha = .72f)).padding(horizontal = 8.dp, vertical = 4.dp))
}

// MARK: Mode screen (mock-up 03 / 04)

@Composable
private fun ModeScreen(instrument: Instrument, accent: Color, mode: CaptureMode, setMode: (CaptureMode) -> Unit, note: String, onBack: () -> Unit, openSky: () -> Unit = {}, openCamera: () -> Unit) {
    val colors = LocalBrandColors.current
    val micro = instrument == Instrument.Microscope
    val enabled = BuildConfig.CAPTURE_VALIDATION_ENABLED
    Column(Modifier.fillMaxSize().safeDrawingPadding()) {
        FlowTopBar(instrument.name, onBack) { StatusChip("On-device", glyph = Glyph.SHIELD) }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            SafetyBanner()
            GlassPanel(Modifier.fillMaxWidth(), corner = 20.dp, accent = true) {
                Row(Modifier.padding(16.dp), horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                    IconTile(if (micro) Glyph.CELL else Glyph.STAR, accent, 52)
                    Column {
                        Text(instrument.name, style = MaterialTheme.typography.titleLarge, color = colors.text)
                        Text(if (micro) "Close-up subjects with the phone camera alone. No clip-on lens." else "Distant subjects and the night sky, with the phone camera alone.",
                            style = MaterialTheme.typography.bodyMedium, color = colors.secondaryText)
                    }
                }
            }
            SectionLabel("Session", Modifier.padding(start = 4.dp, top = 4.dp))
            GlassPanel(Modifier.fillMaxWidth(), corner = 18.dp) {
                Column {
                    InfoRow(Glyph.LENS, accent, "Lens", if (micro) "Closest-focusing rear lens, chosen automatically" else "Longest rear lens, chosen automatically", "Auto")
                    Hairline()
                    val modes = CaptureMode.available(instrument)
                    InfoRow(Glyph.LAYERS, accent, "Capture", mode.detail, mode.label,
                        onClick = { setMode(modes[(modes.indexOf(mode) + 1) % modes.size]) })
                    Hairline()
                    if (!micro) {
                        InfoRow(Glyph.STAR, accent, "Sky now", "Sun, Moon, planets and bright stars from your location, worked out offline", onClick = openSky)
                        Hairline()
                    }
                    InfoRow(Glyph.SHIELD, accent, "Keep original frames", "Always saved with the result for later checks") {
                        Switch(checked = true, onCheckedChange = null, enabled = false, colors = SwitchDefaults.colors(disabledCheckedTrackColor = accent.copy(alpha = .7f)),
                            modifier = Modifier.semantics { stateDescription = "Always on" })
                    }
                }
            }
            SectionLabel("Tips", Modifier.padding(start = 4.dp, top = 4.dp))
            GlassPanel(Modifier.fillMaxWidth(), corner = 18.dp) {
                Text(
                    if (micro) "1  Rest the phone on something steady.\n2  Light the subject evenly, with no direct glare.\n3  Move closer until the preview looks sharp, then capture."
                    else "1  Rest the phone on something steady.\n2  Let your eyes and the screen adjust to the dark.\n3  Keep the Sun out of view at all times.",
                    style = MaterialTheme.typography.bodyMedium.copy(lineHeight = 22.sp), color = colors.secondaryText, modifier = Modifier.padding(14.dp),
                )
            }
            if (note.isNotEmpty()) Text(note, style = MaterialTheme.typography.bodyMedium, color = colors.text, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
        }
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(onClick = openCamera, enabled = enabled, colors = ButtonDefaults.buttonColors(containerColor = accent), shape = RoundedCornerShape(16.dp),
                modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)) {
                GlyphIcon(Glyph.CAMERA, if (colors.dark) colors.background else Color.White, size = 18.dp)
                Spacer(Modifier.width(8.dp))
                Text(if (enabled) "Open camera" else "Camera off in this build", fontWeight = FontWeight.SemiBold)
            }
            Text(
                if (!enabled) "Release builds keep the camera off until the Sponsor authorises a release."
                else if (micro) "Nothing is saved until you press the shutter." else "A Sun safety check is shown before the camera starts.",
                style = MaterialTheme.typography.bodySmall, color = colors.secondaryText, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

// MARK: Sun safety check (mock-up 05)

@Composable
private fun SunSafetySheet(onCancel: () -> Unit, onContinue: () -> Unit) {
    val colors = LocalBrandColors.current
    val caution = cautionColor(colors.dark)
    var understood by remember { mutableStateOf(false) }
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = .55f)).clickable(interactionSource = remember { MutableInteractionSource() }, indication = null, onClick = onCancel)) {
        Column(
            Modifier.align(Alignment.BottomCenter).fillMaxWidth().clip(RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp))
                .background(if (colors.dark) colors.surface else colors.background)
                .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) {}
                .safeDrawingPadding().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Box(Modifier.align(Alignment.CenterHorizontally).size(40.dp, 4.dp).clip(CircleShape).background(colors.hairline))
            Box(Modifier.size(64.dp).clip(RoundedCornerShape(20.dp)).background(caution.copy(alpha = .16f)).border(1.dp, caution.copy(alpha = .5f), RoundedCornerShape(20.dp)),
                contentAlignment = Alignment.Center) { GlyphIcon(Glyph.SUN, caution, size = 34.dp) }
            Text("Never aim at the Sun", style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.Bold), color = colors.text, modifier = Modifier.semantics { heading() })
            Text("Looking at the Sun, directly or through a phone screen, can permanently damage your eyes. It can also damage the camera sensor.",
                style = MaterialTheme.typography.bodyMedium, color = colors.secondaryText)
            GlassPanel(Modifier.fillMaxWidth(), corner = 16.dp) {
                Text("•  Solar observation is not supported by MicroAstra.\n•  Software warnings do not protect eyes or sensors.\n•  Keep the Sun out of frame, including at sunrise and sunset.",
                    style = MaterialTheme.typography.bodyMedium.copy(lineHeight = 22.sp), color = colors.text, modifier = Modifier.padding(14.dp))
            }
            Row(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).clickable(role = Role.Checkbox) { understood = !understood }.heightIn(min = 52.dp)
                    .semantics(mergeDescendants = true) { stateDescription = if (understood) "Checked" else "Not checked" },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Box(
                    Modifier.size(26.dp).clip(RoundedCornerShape(7.dp)).background(if (understood) colors.cosmic else Color.Transparent)
                        .border(2.dp, if (understood) colors.cosmic else colors.secondaryText, RoundedCornerShape(7.dp)),
                    contentAlignment = Alignment.Center,
                ) { if (understood) GlyphIcon(Glyph.CHECK, if (colors.dark) colors.background else Color.White, size = 16.dp) }
                Text("I understand and will keep the Sun out of view", style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium), color = colors.text)
            }
            Button(onClick = onContinue, enabled = understood, colors = ButtonDefaults.buttonColors(containerColor = colors.cosmic), shape = RoundedCornerShape(16.dp),
                modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)) { Text("Continue to camera", fontWeight = FontWeight.SemiBold) }
            OutlinedButton(onClick = onCancel, shape = RoundedCornerShape(16.dp), modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)) { Text("Cancel", color = colors.text) }
        }
    }
}

// MARK: Live camera (mock-up 06)

@Composable
private fun CameraScreen(
    instrument: Instrument, accent: Color, mode: CaptureMode, setMode: (CaptureMode) -> Unit, foreground: Boolean,
    onBack: () -> Unit, openLaboratory: () -> Unit, store: ObservationStore, onBurst: (List<ByteArray>, String, CaptureGeometry?) -> Unit,
) {
    val context = LocalContext.current
    val colors = LocalBrandColors.current
    val placeholder = PreviewHooks.cameraLayout || PreviewHooks.stage == "Camera"
    var status by remember { mutableStateOf(if (placeholder) "Layout preview · no camera running" else "Starting camera…") }
    var cameraReady by remember { mutableStateOf(false) }
    var lensInfo by remember { mutableStateOf<LensInfo?>(null) }
    var zoomSteps by remember { mutableStateOf(listOf(1f)) }
    var zoom by remember { mutableFloatStateOf(1f) }
    var previewDims by remember { mutableStateOf<Size?>(null) }
    var progress by remember { mutableStateOf<Pair<Int, Int>?>(null) }
    var details by remember { mutableStateOf(false) }
    val burstHandler by rememberUpdatedState(onBurst)
    var burstGeometry by remember { mutableStateOf<CaptureGeometry?>(null) }
    // B24 video: the pending set being recorded, when recording started (elapsed clock), its limit, and the last outcome.
    var pendingVideo by remember { mutableStateOf<PendingVideo?>(null) }
    var recordingSince by remember { mutableStateOf<Long?>(null) }
    var recordingLimit by remember { mutableIntStateOf(0) }
    var elapsedMillis by remember { mutableLongStateOf(0L) }
    var videoNote by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    val camera = remember {
        BurstCamera(context, object : BurstCamera.Events {
            override fun status(message: String, ready: Boolean) {
                status = message
                cameraReady = ready
            }

            override fun lens(lens: LensInfo?, zoomSteps: List<Float>, previewSize: Size?) {
                lensInfo = lens
                setSteps(zoomSteps)
                previewDims = previewSize
            }

            override fun progress(captured: Int, requested: Int) {
                progress = captured to requested
            }

            override fun geometry(cameraId: String, zoom: Float, focusDiopters: List<Float?>, minimumFocusDiopters: Float, fieldOfViewDeg: Double?) {
                burstGeometry = CaptureGeometry(cameraId, zoom, focusDiopters, minimumFocusDiopters, fieldOfViewDeg = fieldOfViewDeg)
            }

            override fun burst(frames: List<ByteArray>) {
                progress = null
                burstHandler(frames, lensInfo?.let(LensChoice::describe) ?: "Rear lens", burstGeometry)
                burstGeometry = null
            }

            override fun failed(message: String) {
                progress = null
                status = message
                if (recordingSince == null) pendingVideo?.let { p -> pendingVideo = null; videoNote = message; scope.launch(Dispatchers.IO) { store.discardVideo(p) } }
            }

            override fun videoStarted(allowedSeconds: Int) {
                recordingLimit = allowedSeconds
                elapsedMillis = 0
                videoNote = ""
                recordingSince = android.os.SystemClock.elapsedRealtime()
            }

            override fun videoFinished(result: BurstCamera.VideoResult) {
                recordingSince = null
                val p = pendingVideo ?: return
                pendingVideo = null
                val lens = lensInfo?.let(LensChoice::describe) ?: "Rear lens"
                videoNote = "Saving video…"
                scope.launch {
                    videoNote = withContext(Dispatchers.IO) { VideoSaving.save(store, p, result, lens) }
                }
            }

            private fun setSteps(steps: List<Float>) {
                zoomSteps = steps
                zoom = 1f
            }
        })
    }
    DisposableEffect(camera) { onDispose { camera.release() } }
    LaunchedEffect(foreground) { if (!foreground) camera.close() }
    LaunchedEffect(recordingSince) {
        val since = recordingSince ?: return@LaunchedEffect
        while (true) { elapsedMillis = android.os.SystemClock.elapsedRealtime() - since; kotlinx.coroutines.delay(250) }
    }
    val portrait = LocalConfiguration.current.orientation != Configuration.ORIENTATION_LANDSCAPE
    val recording = recordingSince != null
    val capturing = progress != null || recording || pendingVideo != null

    Column(Modifier.fillMaxSize().safeDrawingPadding()) {
        FlowTopBar(instrument.name, onBack) { StatusChip(if (placeholder) "Preview" else "Live", if (instrument == Instrument.Microscope) ChipTone.MICRO else ChipTone.COSMIC) }
        Column(Modifier.weight(1f).padding(horizontal = 16.dp).padding(bottom = 8.dp), verticalArrangement = Arrangement.spacedBy(CaptureLayout.SPACING.dp)) {
            CompactSafetyLine()
            Box(
                Modifier.fillMaxWidth().weight(1f).heightIn(min = CaptureLayout.MINIMUM_PREVIEW.dp).clip(RoundedCornerShape(24.dp)).background(Color.Black)
                    .border(1.dp, accent.copy(alpha = .5f), RoundedCornerShape(24.dp))
                    .semantics { contentDescription = if (placeholder) "Camera layout preview. No camera is running." else "Live camera preview, not saved until you capture" },
                contentAlignment = Alignment.Center,
            ) {
                if (placeholder) {
                    CameraLayoutPlaceholder()
                } else {
                    val size = previewDims
                    val ratio = if (size == null) 3f / 4f else if (portrait) size.height.toFloat() / size.width else size.width.toFloat() / size.height
                    AndroidView(factory = { ctx ->
                        TextureView(ctx).apply {
                            surfaceTextureListener = object : TextureView.SurfaceTextureListener {
                                override fun onSurfaceTextureAvailable(t: SurfaceTexture, w: Int, h: Int) {
                                    val rotation = when (display?.rotation) { Surface.ROTATION_90 -> 90; Surface.ROTATION_180 -> 180; Surface.ROTATION_270 -> 270; else -> 0 }
                                    camera.open(t, rotation, instrument)
                                }
                                override fun onSurfaceTextureSizeChanged(t: SurfaceTexture, w: Int, h: Int) {}
                                override fun onSurfaceTextureDestroyed(t: SurfaceTexture): Boolean { camera.close(); return true }
                                override fun onSurfaceTextureUpdated(t: SurfaceTexture) {}
                            }
                        }
                    }, modifier = Modifier.aspectRatio(ratio))
                }
                PreviewLabel(
                    when (mode) {
                        CaptureMode.SINGLE -> "SINGLE PHOTO"
                        CaptureMode.STACK -> "STACK · ${mode.frames} FRAMES"
                        CaptureMode.FOCUS -> "FOCUS SWEEP · ${mode.frames} FRAMES"
                        CaptureMode.STARS -> "STARS · ${mode.frames} FRAMES"
                        CaptureMode.LUCKY -> "PLANET · ${mode.frames} FRAMES"
                        CaptureMode.VIDEO -> if (recording) "● REC ${VideoSummary.clock(elapsedMillis)} / ${VideoSummary.clock(recordingLimit * 1000L)} · NO AUDIO" else "VIDEO · UP TO ${VideoPolicy.MAX_SECONDS} S · NO AUDIO"
                    },
                    Modifier.align(Alignment.TopStart).padding(12.dp),
                )
                PreviewLabel(String.format(java.util.Locale.ROOT, "%.1f×", zoom), Modifier.align(Alignment.TopEnd).padding(12.dp))
                PreviewLabel(if (recording) "Recording · tap the shutter to stop" else if (capturing) "Capturing · hold steady" else if (cameraReady || placeholder) "Live · not saved until you capture" else status,
                    Modifier.align(Alignment.BottomStart).padding(12.dp).semantics { liveRegion = LiveRegionMode.Polite })
                progress?.let { (done, total) ->
                    PreviewLabel("Frame ${minOf(done + 1, total)} of $total", Modifier.align(Alignment.Center))
                }
                if (details) {
                    Column(Modifier.align(Alignment.Center).padding(24.dp).clip(RoundedCornerShape(16.dp)).background(Color.Black.copy(alpha = .8f)).padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text("Camera details", color = Color.White, fontWeight = FontWeight.SemiBold)
                        Text(lensInfo?.let(LensChoice::describe) ?: "Lens not reported", color = Color.White, fontSize = 13.sp)
                        Text(previewDims?.let { "Preview ${it.width} × ${it.height}" } ?: "Preview size not reported", color = Color.White, fontSize = 13.sp)
                        Text("Zoom above 1× is a digital crop, not optical magnification.", color = Color.White.copy(alpha = .8f), fontSize = 12.sp)
                    }
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1.2f)) { InstrumentSegments(CaptureMode.available(instrument).map { it to it.label }, mode, accent) { if (!capturing) setMode(it) } }
                if (zoomSteps.size > 1) Box(Modifier.weight(1f)) {
                    InstrumentSegments(zoomSteps.map { it to String.format(java.util.Locale.ROOT, "%.0f×", it) }, zoom, accent) { if (!capturing) { zoom = it; camera.setZoom(it) } }
                }
            }
            Row(Modifier.fillMaxWidth().height(CaptureLayout.BAR.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f), contentAlignment = Alignment.Center) { RoundIconButton(Glyph.GRID, "Open Laboratory", !capturing, openLaboratory) }
                if (mode == CaptureMode.VIDEO) {
                    ShutterButton(accent, !placeholder && foreground && (recording || (cameraReady && !capturing)),
                        label = if (recording) "Stop recording" else "Record video", recording = recording) {
                        if (recording) camera.stopVideo()
                        else {
                            val pending = runCatching { store.beginVideo(instrument, System.currentTimeMillis()) }.getOrNull()
                            if (pending == null) videoNote = "Local storage unavailable. Nothing was recorded."
                            else { pendingVideo = pending; videoNote = ""; camera.startVideo(pending.file, store.freeBytes()) }
                        }
                    }
                } else ShutterButton(accent, !placeholder && cameraReady && !capturing && foreground) {
                    if (mode == CaptureMode.FOCUS) camera.captureFocusSweep(mode.frames) else camera.capture(mode.frames)
                }
                Box(Modifier.weight(1f), contentAlignment = Alignment.Center) { RoundIconButton(Glyph.LENS, if (details) "Hide camera details" else "Show camera details") { details = !details } }
            }
            if (videoNote.isNotEmpty()) Text(videoNote, style = MaterialTheme.typography.bodySmall, color = colors.secondaryText,
                modifier = Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite })
        }
    }
}

/** B24: reads the finished recording back (duration and size from the file itself), writes provenance and commits. */
private object VideoSaving {
    fun save(store: ObservationStore, pending: PendingVideo, result: BurstCamera.VideoResult, lens: String): String {
        if (!result.recorded) { store.discardVideo(pending); return "The recording was too short or failed. Nothing was saved." }
        val retriever = android.media.MediaMetadataRetriever()
        val duration = try {
            retriever.setDataSource(result.file.path)
            retriever.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
        } catch (e: Exception) { null } finally { runCatching { retriever.release() } }
        if (duration == null || duration <= 0) { store.discardVideo(pending); return "The recording could not be read back. Nothing was saved." }
        val bytes = result.file.length()
        val json = VideoSummary.provenance(pending.instrument, pending.createdMillis, "android", lens, result.file.name, duration, bytes,
            result.width, result.height, result.bitsPerSecond, result.allowedSeconds, result.stop)
        return runCatching { store.commitVideo(pending, json) }.fold(
            { "Saved to Laboratory. " + VideoSummary.message(duration, bytes, result.width, result.height, result.stop, result.allowedSeconds) },
            { store.discardVideo(pending); "Storage failed. Nothing was saved." },
        )
    }
}

// MARK: Result (mock-up 07)

@Composable
private fun ResultScreen(
    instrument: Instrument, accent: Color, outcome: ResultProcessor.Outcome?, processing: String, saved: Observation?, saveError: String, synthetic: Boolean,
    onBack: () -> Unit, onDiscard: () -> Unit, onSave: () -> Unit, openLaboratory: () -> Unit, captureAgain: () -> Unit,
    analyse: (AnalysisTool) -> Unit = {},
) {
    val colors = LocalBrandColors.current
    val stack = outcome?.mode != CaptureMode.SINGLE
    Column(Modifier.fillMaxSize().safeDrawingPadding()) {
        FlowTopBar(if (outcome?.mode == CaptureMode.FOCUS) "Focus stack" else if (outcome?.mode == CaptureMode.STARS) "Star stack" else if (outcome?.mode == CaptureMode.LUCKY) "Lucky stack" else if (stack) "Stacked result" else "Photo", onBack) {}
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            val config = LocalConfiguration.current
            Box(
                Modifier.fillMaxWidth().height((config.screenHeightDp * .38f).coerceAtLeast(200f).dp).clip(RoundedCornerShape(24.dp)).background(Color.Black)
                    .border(1.dp, accent.copy(alpha = .5f), RoundedCornerShape(24.dp))
                    .semantics { contentDescription = if (outcome == null || outcome.display == null) "Result not ready" else if (outcome.stacked) "Stacked grey result" else "Captured photo" },
                contentAlignment = Alignment.Center,
            ) {
                val bitmap: Bitmap? = outcome?.display
                if (bitmap != null) Image(bitmap.asImageBitmap(), contentDescription = null, contentScale = ContentScale.Fit, modifier = Modifier.fillMaxSize())
                else GlyphIcon(Glyph.LAYERS, Color.White.copy(alpha = .6f), size = 34.dp)
                PreviewLabel("${instrument.name.uppercase()} · ${if (stack) "STACK" else "SINGLE"}", Modifier.align(Alignment.TopStart).padding(12.dp))
                if (synthetic) PreviewLabel("Synthetic test pattern · not a capture", Modifier.align(Alignment.BottomStart).padding(12.dp))
                else if (outcome?.stacked == true) PreviewLabel("Grey working copy · originals kept", Modifier.align(Alignment.BottomStart).padding(12.dp))
            }
            GlassPanel(Modifier.fillMaxWidth(), corner = 18.dp) {
                Column(Modifier.padding(14.dp).semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (processing.isNotEmpty()) {
                        Text(processing, style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium), color = colors.text)
                        LinearProgressIndicator(Modifier.fillMaxWidth(), color = accent, trackColor = colors.hairline)
                    } else {
                        Text(outcome?.message ?: saveError.ifEmpty { "No result." }, style = MaterialTheme.typography.bodyMedium, color = colors.text)
                    }
                    Text(if (outcome?.mode == CaptureMode.FOCUS) "Shared C++ engine · translation registration · per-pixel sharpest frame" else if (outcome?.mode == CaptureMode.STARS) "Shared C++ engine · star matching (turn and shift) · aligned mean stack" else if (outcome?.mode == CaptureMode.LUCKY) "Shared C++ engine · sharpest frames chosen · translation alignment · mean stack" else "Shared C++ engine · translation registration · aligned mean stack", style = MaterialTheme.typography.bodySmall, color = colors.secondaryText)
                }
            }
            SectionLabel("Details", Modifier.padding(start = 4.dp))
            GlassPanel(Modifier.fillMaxWidth(), corner = 18.dp) {
                Column {
                    val o = outcome
                    InfoRow(null, accent, "Frames requested", null, (o?.mode ?: CaptureMode.STACK).frames.toString())
                    Hairline()
                    InfoRow(null, accent, "Frames aligned", null, if (o == null) "—" else (o.stars?.takeIf { it.status == EngineBridge.OK }?.alignedCount ?: o.lucky?.takeIf { it.status == EngineBridge.OK }?.stackedCount ?: o.shifts?.size ?: 0).toString())
                    Hairline()
                    InfoRow(null, accent, "Largest shift", null, o?.shifts?.let { StackSummary.formatShift(StackSummary.largestShift(it)) } ?: "—")
                    Hairline()
                    InfoRow(null, accent, "Originals kept", null, if (synthetic) "None · synthetic" else if (saved != null) "Yes · saved on this device" else "Yes · with the result")
                }
            }
            if (outcome?.analysis != null && processing.isEmpty()) {
                SectionLabel("Analyse", Modifier.padding(start = 4.dp))
                GlassPanel(Modifier.fillMaxWidth(), corner = 18.dp) {
                    Column {
                        AnalysisTool.available(instrument).forEachIndexed { i, t ->
                            if (i > 0) Hairline()
                            InfoRow(Glyph.ARROW_OUT, accent, t.title, null, onClick = { analyse(t) })
                        }
                    }
                }
            }
            Text("Shifts are measured on the grey working copy (longest side ${Gray8.MAX_SIDE} px). Values are engineering outputs, not measurements.",
                style = MaterialTheme.typography.bodySmall, color = colors.secondaryText, modifier = Modifier.padding(horizontal = 4.dp))
            if (saveError.isNotEmpty() && outcome != null) Text(saveError, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.error)
        }
        Row(Modifier.padding(16.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            if (saved == null) {
                OutlinedButton(onClick = onDiscard, enabled = processing.isEmpty() && !synthetic, shape = RoundedCornerShape(16.dp), modifier = Modifier.weight(1f).heightIn(min = 52.dp)) {
                    GlyphIcon(Glyph.TRASH, colors.text, size = 16.dp); Spacer(Modifier.width(6.dp)); Text("Discard", color = colors.text)
                }
                Button(onClick = onSave, enabled = outcome != null && processing.isEmpty() && !synthetic, colors = ButtonDefaults.buttonColors(containerColor = accent),
                    shape = RoundedCornerShape(16.dp), modifier = Modifier.weight(1.6f).heightIn(min = 52.dp)) { Text("Save to Laboratory", fontWeight = FontWeight.SemiBold) }
            } else {
                OutlinedButton(onClick = captureAgain, shape = RoundedCornerShape(16.dp), modifier = Modifier.weight(1f).heightIn(min = 52.dp)) { Text("Capture again", color = colors.text) }
                Button(onClick = openLaboratory, colors = ButtonDefaults.buttonColors(containerColor = accent), shape = RoundedCornerShape(16.dp),
                    modifier = Modifier.weight(1.6f).heightIn(min = 52.dp)) { Text("Saved · open Laboratory", fontWeight = FontWeight.SemiBold) }
            }
        }
    }
}

/** Debug-only: runs the real engine on a labelled synthetic pattern so CI screenshots show the result layout. */
private object SyntheticPreview {
    fun outcome(instrument: Instrument): ResultProcessor.Outcome {
        val w = 360
        val h = 270
        val rnd = java.util.Random(19L)
        val noise = IntArray((w + 48) * (h + 48)) { rnd.nextInt(200) }
        val stride = w + 48
        fun base(x: Int, y: Int): Int {
            var sum = 0
            for (j in -4..4) for (i in -4..4) sum += noise[(y + 24 + j).coerceIn(0, h + 47) * stride + (x + 24 + i).coerceIn(0, stride - 1)]
            return ((sum / 81 - 100) * 8 + 128).coerceIn(0, 255)
        }
        val applied = listOf(0 to 0, 6 to -3, -9 to 5, 3 to 11, -2 to -7, 12 to 4, -14 to -10, 8 to 15)
        val frames = applied.map { (dx, dy) -> ByteArray(w * h) { k -> base(k % w - dx, k / w - dy).toByte() } }
        val burst = EngineBridge.burstStack(frames, w, h)
        val bitmap = burst.pixels?.let { px ->
            val argb = IntArray(px.size) { i -> val v = px[i].toInt() and 255; (0xff shl 24) or (v shl 16) or (v shl 8) or v }
            Bitmap.createBitmap(argb, burst.width, burst.height, Bitmap.Config.ARGB_8888)
        }
        val status = StackSummary.statusName(burst.status)
        val input = ProvenanceInput(instrument, 0, "android", CaptureMode.STACK, "Synthetic", CaptureMode.STACK.frames, emptyList(), EngineBridge.version(), status,
            w, h, burst.shifts.takeIf { burst.status == EngineBridge.OK }, null, burst.width.takeIf { it > 0 }, burst.height.takeIf { it > 0 })
        return ResultProcessor.Outcome(instrument, CaptureMode.STACK, emptyList(), bitmap, null, burst.shifts.takeIf { burst.status == EngineBridge.OK }, input,
            if (burst.status == EngineBridge.OK) "Synthetic test pattern: ${frames.size} shifted copies aligned and stacked by the engine ($status). Not a capture."
            else "Synthetic test pattern: engine returned $status. Not a capture.")
    }
}
