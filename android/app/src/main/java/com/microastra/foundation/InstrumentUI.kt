package com.microastra.foundation

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.ripple
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin

// Instrument-grade building blocks shared by the Microscope, Telescope, Laboratory and Settings screens.
// Everything here is display chrome: it never alters originals and never presents graphics as observations.
// Mirrors ios/Sources/InstrumentUI.swift.

/** Downsampled preview of a stored original (never the original itself); null if it cannot be decoded. */
fun observationThumbnail(item: Observation, maxPixel: Int): Bitmap? = if (item.video != null) videoThumbnail(item.video, maxPixel) else runCatching {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeFile(item.file.path, bounds)
    require(bounds.outWidth > 0 && bounds.outHeight > 0)
    var sample = 1
    while (maxOf(bounds.outWidth, bounds.outHeight) / sample > maxPixel) sample *= 2
    val decoded = BitmapFactory.decodeFile(item.file.path, BitmapFactory.Options().apply { inSampleSize = sample })
        ?.takeIf { it.width <= maxPixel && it.height <= maxPixel } ?: return@runCatching null
    // Show JPEG originals upright (EXIF orientation); the stored bytes are never changed.
    val degrees = if (item.file.name.endsWith(".jpg")) runCatching {
        when (android.media.ExifInterface(item.file.path).getAttributeInt(android.media.ExifInterface.TAG_ORIENTATION, 1)) {
            android.media.ExifInterface.ORIENTATION_ROTATE_90 -> 90f
            android.media.ExifInterface.ORIENTATION_ROTATE_180 -> 180f
            android.media.ExifInterface.ORIENTATION_ROTATE_270 -> 270f
            else -> 0f
        }
    }.getOrDefault(0f) else 0f
    if (degrees == 0f) decoded
    else Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, android.graphics.Matrix().apply { postRotate(degrees) }, true)
}.getOrNull()

/** B24: first frame of a saved recording, downsampled for display (the recording is never changed). */
private fun videoThumbnail(file: java.io.File, maxPixel: Int): Bitmap? {
    val retriever = android.media.MediaMetadataRetriever()
    return try {
        retriever.setDataSource(file.path)
        val frame = retriever.getFrameAtTime(0) ?: return null
        val scale = minOf(1f, maxPixel.toFloat() / maxOf(frame.width, frame.height))
        if (scale >= 1f) frame else Bitmap.createScaledBitmap(frame, maxOf(1, (frame.width * scale).toInt()), maxOf(1, (frame.height * scale).toInt()), true)
    } catch (e: Exception) {
        null
    } finally {
        runCatching { retriever.release() }
    }
}

// MARK: Glyphs (drawn, so no icon dependency)

enum class Glyph { PLUS, MINUS, CAMERA, CHIP, SPARK, TEXT_SIZE, MOTION, REFRESH, RESET, UP, DOWN, LEFT, RIGHT, LOCK, WARNING, CHEVRON_DOWN, ARROW_OUT, GEAR, GRID, BACK, STOP, SUN, LAYERS, LENS, SHIELD, CHECK, TRASH, CELL, STAR }

@Composable
fun GlyphIcon(glyph: Glyph, tint: Color, modifier: Modifier = Modifier, size: Dp = 18.dp) {
    Canvas(modifier.size(size)) { drawGlyph(glyph, tint) }
}

fun DrawScope.drawGlyph(glyph: Glyph, tint: Color) {
    val w = size.width
    val s = Stroke(width = w * 0.11f, cap = StrokeCap.Round, join = androidx.compose.ui.graphics.StrokeJoin.Round)
    fun chevron(a: Offset, b: Offset, c: Offset) = drawPath(Path().apply { moveTo(a.x, a.y); lineTo(b.x, b.y); lineTo(c.x, c.y) }, tint, style = s)
    when (glyph) {
        Glyph.PLUS -> { drawLine(tint, Offset(w * .22f, w * .5f), Offset(w * .78f, w * .5f), s.width, StrokeCap.Round); drawLine(tint, Offset(w * .5f, w * .22f), Offset(w * .5f, w * .78f), s.width, StrokeCap.Round) }
        Glyph.MINUS -> drawLine(tint, Offset(w * .22f, w * .5f), Offset(w * .78f, w * .5f), s.width, StrokeCap.Round)
        Glyph.CAMERA -> {
            drawRoundRect(tint, Offset(w * .1f, w * .3f), Size(w * .8f, w * .55f), androidx.compose.ui.geometry.CornerRadius(w * .1f), style = s)
            drawLine(tint, Offset(w * .36f, w * .22f), Offset(w * .64f, w * .22f), s.width, StrokeCap.Round)
            drawCircle(tint, w * .14f, Offset(w * .5f, w * .575f), style = s)
        }
        Glyph.CHIP -> {
            drawRoundRect(tint, Offset(w * .25f, w * .25f), Size(w * .5f, w * .5f), androidx.compose.ui.geometry.CornerRadius(w * .08f), style = s)
            for (k in 0..2) {
                val t = w * (.35f + k * .15f)
                drawLine(tint, Offset(t, w * .08f), Offset(t, w * .25f), s.width * .8f); drawLine(tint, Offset(t, w * .75f), Offset(t, w * .92f), s.width * .8f)
                drawLine(tint, Offset(w * .08f, t), Offset(w * .25f, t), s.width * .8f); drawLine(tint, Offset(w * .75f, t), Offset(w * .92f, t), s.width * .8f)
            }
        }
        Glyph.SPARK -> drawPath(Path().apply {
            moveTo(w * .5f, w * .08f); quadraticBezierTo(w * .55f, w * .45f, w * .92f, w * .5f); quadraticBezierTo(w * .55f, w * .55f, w * .5f, w * .92f)
            quadraticBezierTo(w * .45f, w * .55f, w * .08f, w * .5f); quadraticBezierTo(w * .45f, w * .45f, w * .5f, w * .08f); close()
        }, tint)
        Glyph.TEXT_SIZE -> {
            drawPath(Path().apply { moveTo(w * .08f, w * .85f); lineTo(w * .32f, w * .2f); lineTo(w * .56f, w * .85f) }, tint, style = s)
            drawLine(tint, Offset(w * .17f, w * .6f), Offset(w * .47f, w * .6f), s.width)
            drawPath(Path().apply { moveTo(w * .6f, w * .85f); lineTo(w * .76f, w * .45f); lineTo(w * .92f, w * .85f) }, tint, style = s)
        }
        Glyph.MOTION -> for (k in 0..2) drawArc(tint, -60f, 120f, false, Offset(w * (.05f + k * .14f), w * (.2f + k * .0f)), Size(w * .6f, w * .6f), style = s)
        Glyph.UP -> chevron(Offset(w * .2f, w * .65f), Offset(w * .5f, w * .35f), Offset(w * .8f, w * .65f))
        Glyph.DOWN, Glyph.CHEVRON_DOWN -> chevron(Offset(w * .2f, w * .38f), Offset(w * .5f, w * .68f), Offset(w * .8f, w * .38f))
        Glyph.LEFT, Glyph.BACK -> chevron(Offset(w * .62f, w * .2f), Offset(w * .32f, w * .5f), Offset(w * .62f, w * .8f))
        Glyph.RIGHT -> chevron(Offset(w * .38f, w * .2f), Offset(w * .68f, w * .5f), Offset(w * .38f, w * .8f))
        Glyph.STOP -> drawRoundRect(tint, Offset(w * .2f, w * .2f), Size(w * .6f, w * .6f), androidx.compose.ui.geometry.CornerRadius(w * .1f))
        Glyph.REFRESH, Glyph.RESET -> {
            val ccw = glyph == Glyph.RESET
            val start = if (ccw) 220f else -40f
            val sweep = if (ccw) -270f else 270f
            drawArc(tint, start, sweep, false, Offset(w * .2f, w * .2f), Size(w * .6f, w * .6f), style = s)
            val a = Math.toRadians((start + sweep).toDouble())
            val p = Offset(w * .5f + w * .3f * cos(a).toFloat(), w * .5f + w * .3f * sin(a).toFloat())
            val d = if (ccw) -1f else 1f
            val t = Offset(-sin(a).toFloat() * d, cos(a).toFloat() * d)
            val n = Offset(cos(a).toFloat(), sin(a).toFloat())
            drawPath(Path().apply {
                moveTo(p.x + t.x * w * .2f, p.y + t.y * w * .2f)
                lineTo(p.x + n.x * w * .13f, p.y + n.y * w * .13f)
                lineTo(p.x - n.x * w * .13f, p.y - n.y * w * .13f)
                close()
            }, tint)
        }
        Glyph.LOCK -> {
            drawRoundRect(tint, Offset(w * .2f, w * .45f), Size(w * .6f, w * .45f), androidx.compose.ui.geometry.CornerRadius(w * .08f))
            drawArc(tint, 180f, 180f, false, Offset(w * .3f, w * .15f), Size(w * .4f, w * .55f), style = s)
        }
        Glyph.WARNING -> {
            drawPath(Path().apply { moveTo(w * .5f, w * .1f); lineTo(w * .95f, w * .88f); lineTo(w * .05f, w * .88f); close() }, tint)
            drawLine(Color.Black.copy(alpha = .75f), Offset(w * .5f, w * .38f), Offset(w * .5f, w * .62f), w * .1f, StrokeCap.Round)
            drawCircle(Color.Black.copy(alpha = .75f), w * .055f, Offset(w * .5f, w * .76f))
        }
        Glyph.ARROW_OUT -> {
            drawLine(tint, Offset(w * .28f, w * .72f), Offset(w * .72f, w * .28f), s.width, StrokeCap.Round)
            chevron(Offset(w * .38f, w * .28f), Offset(w * .72f, w * .28f), Offset(w * .72f, w * .62f))
        }
        Glyph.GEAR -> {
            for (i in 0 until 8) {
                val a = i * PI / 4
                drawLine(tint, Offset(w * .5f + w * .26f * cos(a).toFloat(), w * .5f + w * .26f * sin(a).toFloat()),
                    Offset(w * .5f + w * .42f * cos(a).toFloat(), w * .5f + w * .42f * sin(a).toFloat()), w * .14f, StrokeCap.Round)
            }
            drawCircle(tint, w * .27f, Offset(w * .5f, w * .5f), style = s)
        }
        Glyph.GRID -> for (r in 0..1) for (c in 0..1)
            drawRoundRect(tint, Offset(w * (.14f + c * .4f), w * (.14f + r * .4f)), Size(w * .32f, w * .32f), androidx.compose.ui.geometry.CornerRadius(w * .06f), style = s)
        Glyph.SUN -> {
            drawCircle(tint, w * .17f, Offset(w * .5f, w * .5f), style = s)
            for (i in 0 until 8) {
                val a = i * PI / 4
                drawLine(tint, Offset(w * .5f + w * .3f * cos(a).toFloat(), w * .5f + w * .3f * sin(a).toFloat()),
                    Offset(w * .5f + w * .42f * cos(a).toFloat(), w * .5f + w * .42f * sin(a).toFloat()), s.width, StrokeCap.Round)
            }
            drawLine(tint, Offset(w * .12f, w * .88f), Offset(w * .88f, w * .12f), s.width * 1.2f, StrokeCap.Round)
        }
        Glyph.LAYERS -> for (k in 0..2) {
            val y = w * (.2f + k * .2f)
            drawPath(Path().apply { moveTo(w * .1f, y + w * .15f); lineTo(w * .5f, y); lineTo(w * .9f, y + w * .15f); lineTo(w * .5f, y + w * .3f); close() }, tint.copy(alpha = if (k == 0) 1f else .6f), style = s)
        }
        Glyph.LENS -> drawPath(Path().apply { moveTo(w * .5f, w * .08f); quadraticBezierTo(w * .78f, w * .5f, w * .5f, w * .92f); quadraticBezierTo(w * .22f, w * .5f, w * .5f, w * .08f); close() }, tint, style = s)
        Glyph.SHIELD -> {
            drawPath(Path().apply { moveTo(w * .5f, w * .08f); lineTo(w * .85f, w * .22f); lineTo(w * .85f, w * .48f); quadraticBezierTo(w * .85f, w * .8f, w * .5f, w * .93f); quadraticBezierTo(w * .15f, w * .8f, w * .15f, w * .48f); lineTo(w * .15f, w * .22f); close() }, tint, style = s)
            chevron(Offset(w * .34f, w * .5f), Offset(w * .46f, w * .62f), Offset(w * .67f, w * .4f))
        }
        Glyph.CHECK -> chevron(Offset(w * .2f, w * .52f), Offset(w * .42f, w * .74f), Offset(w * .82f, w * .3f))
        Glyph.TRASH -> {
            drawLine(tint, Offset(w * .15f, w * .28f), Offset(w * .85f, w * .28f), s.width, StrokeCap.Round)
            drawLine(tint, Offset(w * .38f, w * .28f), Offset(w * .38f, w * .15f), s.width, StrokeCap.Round)
            drawLine(tint, Offset(w * .38f, w * .15f), Offset(w * .62f, w * .15f), s.width, StrokeCap.Round)
            drawLine(tint, Offset(w * .62f, w * .15f), Offset(w * .62f, w * .28f), s.width, StrokeCap.Round)
            drawPath(Path().apply { moveTo(w * .25f, w * .3f); lineTo(w * .3f, w * .88f); lineTo(w * .7f, w * .88f); lineTo(w * .75f, w * .3f) }, tint, style = s)
        }
        Glyph.CELL -> {
            drawCircle(tint, w * .4f, Offset(w * .5f, w * .5f), style = s)
            drawCircle(tint.copy(alpha = .4f), w * .12f, Offset(w * .42f, w * .42f))
            drawCircle(tint, w * .05f, Offset(w * .66f, w * .6f))
        }
        Glyph.STAR -> {
            drawCircle(tint, w * .4f, Offset(w * .5f, w * .5f), style = s)
            drawPath(Path().apply {
                moveTo(w * .5f, w * .26f); lineTo(w * .55f, w * .45f); lineTo(w * .74f, w * .5f); lineTo(w * .55f, w * .55f)
                lineTo(w * .5f, w * .74f); lineTo(w * .45f, w * .55f); lineTo(w * .26f, w * .5f); lineTo(w * .45f, w * .45f); close()
            }, tint)
        }
    }
}

// MARK: Chips and labels

enum class ChipTone { NEUTRAL, MICRO, COSMIC, CAUTION, RESTRICTED }

fun cautionColor(dark: Boolean) = if (dark) Color(0xFFFCD34D) else Color(0xFF8A4C00)

@Composable
fun StatusChip(text: String, tone: ChipTone = ChipTone.NEUTRAL, glyph: Glyph? = null, forceDark: Boolean = false) {
    val base = LocalBrandColors.current
    val colors = if (forceDark) brandColors(true) else base
    val tint = when (tone) {
        ChipTone.NEUTRAL, ChipTone.RESTRICTED -> colors.secondaryText
        ChipTone.MICRO -> colors.micro
        ChipTone.COSMIC -> colors.cosmic
        ChipTone.CAUTION -> cautionColor(colors.dark)
    }
    val fg = if (tone == ChipTone.NEUTRAL || tone == ChipTone.RESTRICTED) colors.text.copy(alpha = .85f) else tint
    Row(
        Modifier.clip(CircleShape).background(tint.copy(alpha = if (colors.dark) .16f else .12f))
            .border(0.5.dp, tint.copy(alpha = .35f), CircleShape).padding(horizontal = 9.dp, vertical = 5.dp)
            .semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        if (glyph != null) GlyphIcon(glyph, fg, size = 11.dp) else Box(Modifier.size(6.dp).clip(CircleShape).background(tint))
        Text(text.uppercase(), color = fg, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, letterSpacing = 0.6.sp, maxLines = 1)
    }
}

@Composable
fun SectionLabel(text: String, modifier: Modifier = Modifier) {
    Text(text.uppercase(), style = BrandLabel, color = LocalBrandColors.current.secondaryText, modifier = modifier.semantics { heading() })
}

/** The one solar-safety notice for an instrument. High contrast, never animated, always visible. */
@Composable
fun SafetyBanner() {
    val dark = LocalBrandColors.current.dark
    val fg = cautionColor(dark)
    val shape = RoundedCornerShape(14.dp)
    Row(
        Modifier.fillMaxWidth().clip(shape).background(fg.copy(alpha = if (dark) .16f else .10f)).border(1.dp, fg.copy(alpha = .45f), shape).padding(12.dp)
            .semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        GlyphIcon(Glyph.WARNING, fg, Modifier.padding(top = 1.dp), 18.dp)
        Text(
            "Never point your eyes or camera at the Sun. Solar observation is excluded, and software warnings do not protect eyes or sensors.",
            style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium),
            color = if (dark) Color(0xFFFDF3C7) else Color(0xFF3D2200),
        )
    }
}

// MARK: Progressive disclosure

@Composable
fun DetailCard(title: String, glyph: Glyph = Glyph.ARROW_OUT, summary: String? = null, accent: Color? = null, content: @Composable ColumnScope.() -> Unit) {
    val colors = LocalBrandColors.current
    val reduce = LocalReduceMotion.current
    var open by rememberSaveable(title) { mutableStateOf(false) }
    val rotation by androidx.compose.animation.core.animateFloatAsState(if (open) 180f else 0f, if (reduce) tween(0) else spring(), label = "chevron")
    val tint = accent ?: colors.micro
    GlassPanel(Modifier.fillMaxWidth(), corner = 18.dp) {
        Column {
            Row(
                Modifier.fillMaxWidth().clickable(role = Role.Button, onClickLabel = if (open) "Collapse" else "Expand") { open = !open }
                    .heightIn(min = 56.dp).padding(14.dp)
                    .semantics(mergeDescendants = true) { stateDescription = if (open) "Expanded" else "Collapsed" },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Box(Modifier.size(30.dp).clip(CircleShape).background(tint.copy(alpha = .12f)), contentAlignment = Alignment.Center) { GlyphIcon(glyph, tint, size = 14.dp) }
                Column(Modifier.weight(1f)) {
                    Text(title, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold), color = colors.text)
                    if (summary != null) Text(summary, style = MaterialTheme.typography.bodySmall, color = colors.secondaryText, maxLines = 2)
                }
                GlyphIcon(Glyph.CHEVRON_DOWN, colors.secondaryText, Modifier.rotate(rotation), 14.dp)
            }
            AnimatedVisibility(open, enter = if (reduce) fadeIn(tween(0)) else expandVertically() + fadeIn(), exit = if (reduce) fadeOut(tween(0)) else shrinkVertically() + fadeOut()) {
                Column {
                    HorizontalDivider(color = colors.hairline)
                    CompositionLocalProvider(androidx.compose.material3.LocalTextStyle provides MaterialTheme.typography.bodyMedium.copy(color = colors.text)) {
                        Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp), content = content)
                    }
                }
            }
        }
    }
}

// MARK: Dial

/**
 * A ruler that slides under a fixed needle, like a focus or contrast ring. Drag to change; TalkBack can adjust it
 * as a slider. A light haptic tick marks every step.
 */
@Composable
fun InstrumentDial(title: String, value: Float, range: ClosedFloatingPointRange<Float>, step: Float, accent: Color, format: (Float) -> String, onChange: (Float) -> Unit) {
    val colors = LocalBrandColors.current
    val haptics = LocalHapticFeedback.current
    val current by rememberUpdatedState(value)
    val change by rememberUpdatedState(onChange)
    val spacingPx = with(androidx.compose.ui.platform.LocalDensity.current) { 14.dp.toPx() }
    fun clamp(v: Float) = v.coerceIn(range.start, range.endInclusive)
    fun snap(v: Float) = clamp((v / step).roundToInt() * step)
    Column(
        Modifier.fillMaxWidth().semantics(mergeDescendants = true) {
            contentDescription = title
            stateDescription = format(value)
            progressBarRangeInfo = ProgressBarRangeInfo(value, range, ((range.endInclusive - range.start) / step).roundToInt() - 1)
            setProgress { target -> onChange(snap(target)); true }
        },
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(title.uppercase(), color = colors.secondaryText, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, letterSpacing = .8.sp, modifier = Modifier.weight(1f))
            Text(format(value), color = colors.text, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
        }
        var drag by remember { mutableFloatStateOf(0f) }
        var lastStep by remember { mutableIntStateOf(0) }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        RoundIconButton(Glyph.MINUS, "Decrease ${title.lowercase()}", value > range.start) { onChange(snap(value - step)) }
        Canvas(
            Modifier.weight(1f).height(34.dp)
                .pointerInput(range, step) {
                    detectHorizontalDragGestures(
                        onDragStart = { drag = 0f; lastStep = (current / step).roundToInt() },
                        onDragEnd = { change(snap(current)) },
                        onDragCancel = { change(snap(current)) },
                    ) { pointer, amount ->
                        pointer.consume()
                        drag += amount
                        val next = clamp(current - amount / spacingPx * step)
                        change(next)
                        val s = (next / step).roundToInt()
                        if (s != lastStep) { lastStep = s; haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove) }
                    }
                }
        ) {
            val mid = size.width / 2f
            val steps = ((range.endInclusive - range.start) / step).roundToInt()
            val position = (value - range.start) / step * spacingPx
            for (i in 0..steps) {
                val x = mid - position + i * spacingPx
                if (x < -2f || x > size.width + 2f) continue
                val major = i % 4 == 0
                val fade = 1f - min(abs(x - mid) / mid, 1f) * .85f
                drawLine(colors.text.copy(alpha = (if (major) .75f else .4f) * fade), Offset(x, size.height * (if (major) .18f else .38f)), Offset(x, size.height * .82f), if (major) 1.6.dp.toPx() else 1.dp.toPx())
            }
            drawLine(accent, Offset(mid, 0f), Offset(mid, size.height), 2.5.dp.toPx(), StrokeCap.Round)
            drawCircle(accent, 4.dp.toPx(), Offset(mid, 2.dp.toPx()))
        }
        RoundIconButton(Glyph.PLUS, "Increase ${title.lowercase()}", value < range.endInclusive) { onChange(snap(value + step)) }
        }
    }
}

// MARK: Segmented control

@Composable
fun <T> InstrumentSegments(options: List<Pair<T, String>>, selection: T, accent: Color, onSelect: (T) -> Unit) {
    val colors = LocalBrandColors.current
    val reduce = LocalReduceMotion.current
    Row(
        Modifier.fillMaxWidth().clip(CircleShape).background(if (colors.dark) colors.elevated else colors.hairline.copy(alpha = .5f)).padding(3.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        options.forEach { (key, label) ->
            val on = key == selection
            val bg by animateColorAsState(if (on) accent else Color.Transparent, if (reduce) tween(0) else spring(stiffness = Spring.StiffnessMediumLow), label = "segment")
            Box(
                Modifier.weight(1f).heightIn(min = 48.dp).clip(CircleShape).background(bg)
                    .clickable(role = Role.Tab) { onSelect(key) }.semantics { selected = on },
                contentAlignment = Alignment.Center,
            ) {
                Text(label, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = if (on) (if (colors.dark) colors.background else Color.White) else colors.secondaryText)
            }
        }
    }
}

// MARK: Round icon button

@Composable
fun RoundIconButton(glyph: Glyph, label: String, enabled: Boolean = true, onClick: () -> Unit) {
    val colors = LocalBrandColors.current
    val interaction = remember { MutableInteractionSource() }
    Box(
        Modifier.size(48.dp).pressScale(interaction).clip(CircleShape)
            .background(if (colors.dark) colors.elevated else colors.surface).border(1.dp, colors.hairline, CircleShape)
            .clickable(interaction, ripple(), enabled = enabled, role = Role.Button, onClick = onClick)
            .graphicsLayer { alpha = if (enabled) 1f else .35f }
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) { GlyphIcon(glyph, colors.text, size = 18.dp) }
}

// MARK: Shutter

/** Capture shutter: 72 dp ring with a filled centre, always the same size and place under the live preview. */
@Composable
fun ShutterButton(accent: Color, enabled: Boolean, label: String = "Capture original", recording: Boolean = false, onClick: () -> Unit) {
    val colors = LocalBrandColors.current
    val ring = if (enabled) accent else colors.hairline
    val core = if (recording) Color(0xFFE5484D) else if (enabled) accent else colors.secondaryText.copy(alpha = .35f)
    Box(
        Modifier.size(CaptureLayout.SHUTTER.dp).clip(CircleShape).border(4.dp, ring, CircleShape)
            .clickable(enabled = enabled, role = Role.Button, onClickLabel = if (label == "Capture original") "Save a standard photo to Laboratory" else label, onClick = onClick)
            .semantics { contentDescription = label }
            .padding(if (recording) 20.dp else 9.dp).clip(if (recording) RoundedCornerShape(6.dp) else CircleShape).background(core),
    )
}

/** Debug-only stand-in for the live preview in CI layout screenshots. Plainly labelled; not an image of anything. */
@Composable
fun CameraLayoutPlaceholder() {
    Box(Modifier.fillMaxSize().background(Color(0xFF10131C)), contentAlignment = Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            for (i in 1..2) {
                val x = size.width * i / 3f; val y = size.height * i / 3f
                drawLine(Color.White.copy(alpha = .14f), Offset(x, 0f), Offset(x, size.height), 2f)
                drawLine(Color.White.copy(alpha = .14f), Offset(0f, y), Offset(size.width, y), 2f)
            }
        }
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.clearAndSetSemantics {}) {
            GlyphIcon(Glyph.CAMERA, Color.White.copy(alpha = .85f), size = 26.dp)
            Text("Camera layout preview", color = Color.White.copy(alpha = .85f), style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold))
            Text("No camera is running", color = Color.White.copy(alpha = .85f), style = MaterialTheme.typography.bodySmall)
        }
    }
}

// MARK: Observation viewport

/**
 * The observation viewer. It fills most of the instrument screen, carries an instrument reticle, a source badge and
 * the display-zoom readout, and supports pinch, drag (telescope) and double-tap reset. [zoom] and [pan] are relative
 * display transforms only (pan in fractions of the viewer, bounded by (zoom-1)/2).
 */
@Composable
fun ObservationViewport(
    instrument: Instrument, sourceBadge: String, synthetic: Boolean, live: Boolean,
    zoom: Float, panX: Float, panY: Float, allowPan: Boolean, description: String,
    onTransform: (zoom: Float, panX: Float, panY: Float) -> Unit,
    modifier: Modifier = Modifier,
    content: @Composable BoxScope.() -> Unit,
) {
    val colors = LocalBrandColors.current
    val accent = if (instrument == Instrument.Microscope) colors.micro else colors.cosmic
    val shape = RoundedCornerShape(26.dp)
    val z by rememberUpdatedState(zoom)
    val px by rememberUpdatedState(panX)
    val py by rememberUpdatedState(panY)
    val transform by rememberUpdatedState(onTransform)
    Box(
        modifier.fillMaxWidth().clip(shape).background(Color.Black)
            .border(1.dp, Brush.linearGradient(listOf(accent.copy(alpha = .65f), colors.hairline.copy(alpha = .6f))), shape)
            .then(if (live) Modifier else Modifier
                .pointerInput(allowPan) {
                    detectTransformGestures { _, pan, gestureZoom, _ ->
                        val nz = (z * gestureZoom).coerceIn(1f, 4f)
                        val b = (nz - 1f) / 2f
                        if (allowPan) transform(nz, (px + pan.x / size.width).coerceIn(-b, b), (py + pan.y / size.height).coerceIn(-b, b))
                        else transform(nz, 0f, 0f)
                    }
                }
                .pointerInput(Unit) { detectTapGestures(onDoubleTap = { transform(1f, 0f, 0f) }) })
            .semantics(mergeDescendants = true) {
                contentDescription = description
                stateDescription = if (live) "Live preview" else "Display zoom ${InstrumentFormat.zoom(zoom)}"
                if (!live) {
                    progressBarRangeInfo = ProgressBarRangeInfo(zoom, 1f..4f, 11)
                    setProgress { t -> val nz = ((t / .25f).roundToInt() * .25f).coerceIn(1f, 4f); val b = (nz - 1f) / 2f; onTransform(nz, panX.coerceIn(-b, b), panY.coerceIn(-b, b)); true }
                }
            },
    ) {
        Box(
            Modifier.fillMaxSize().clipToBounds().graphicsLayer {
                if (!live) { scaleX = zoom; scaleY = zoom; translationX = size.width * panX; translationY = size.height * panY }
            },
            contentAlignment = Alignment.Center, content = content,
        )
        ReticleOverlay(instrument, accent, Modifier.fillMaxSize())
        Row(Modifier.fillMaxWidth().padding(12.dp).align(Alignment.TopStart), verticalAlignment = Alignment.Top) {
            Box(Modifier.clip(CircleShape).background(Color.Black.copy(alpha = .85f))) { StatusChip(sourceBadge, if (live) (if (instrument == Instrument.Microscope) ChipTone.MICRO else ChipTone.COSMIC) else if (synthetic) ChipTone.CAUTION else ChipTone.MICRO, forceDark = true) }
            Spacer(Modifier.weight(1f))
            if (!live) Text(InstrumentFormat.zoom(zoom), color = Color.White, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold, fontSize = 13.sp,
                modifier = Modifier.clip(CircleShape).background(Color.Black.copy(alpha = .85f)).padding(horizontal = 9.dp, vertical = 5.dp))
        }
        Text(
            if (live) "Live preview · not saved until you capture" else "Display only · not optical magnification",
            color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Medium,
            modifier = Modifier.align(Alignment.BottomStart).padding(12.dp).clip(CircleShape).background(Color.Black.copy(alpha = .85f)).padding(horizontal = 9.dp, vertical = 5.dp),
        )
    }
}

/** Decorative instrument chrome: a graduated field stop for the microscope, framing brackets for the telescope. */
@Composable
fun ReticleOverlay(instrument: Instrument, accent: Color, modifier: Modifier = Modifier) {
    Canvas(modifier.clearAndSetSemantics {}) {
        val cx = size.width / 2f
        val cy = size.height / 2f
        val u = density
        if (instrument == Instrument.Microscope) {
            val r = min(size.width, size.height) * .47f
            val stop = Path().apply {
                fillType = PathFillType.EvenOdd
                addRect(Rect(Offset.Zero, size))
                addOval(Rect(Offset(cx, cy), r))
            }
            drawPath(stop, Color.Black.copy(alpha = .55f))
            drawCircle(accent.copy(alpha = .7f), r, Offset(cx, cy), style = Stroke(1.2f * u))
            for (i in 0 until 72) {
                val a = i * PI / 36
                val inner = r - (if (i % 6 == 0) 9f else 4f) * u
                drawLine(Color.White.copy(alpha = if (i % 6 == 0) .55f else .25f),
                    Offset(cx + inner * cos(a).toFloat(), cy + inner * sin(a).toFloat()), Offset(cx + r * cos(a).toFloat(), cy + r * sin(a).toFloat()), u)
            }
            for ((dx, dy) in listOf(1f to 0f, -1f to 0f, 0f to 1f, 0f to -1f))
                drawLine(accent.copy(alpha = .85f), Offset(cx + dx * 8 * u, cy + dy * 8 * u), Offset(cx + dx * 22 * u, cy + dy * 22 * u), 1.2f * u)
        } else {
            val inset = 18f * u
            val arm = 22f * u
            val w = size.width
            val h = size.height
            for ((p, sgn) in listOf(Offset(inset, inset) to Offset(1f, 1f), Offset(w - inset, inset) to Offset(-1f, 1f), Offset(inset, h - inset) to Offset(1f, -1f), Offset(w - inset, h - inset) to Offset(-1f, -1f))) {
                drawPath(Path().apply { moveTo(p.x + sgn.x * arm, p.y); lineTo(p.x, p.y); lineTo(p.x, p.y + sgn.y * arm) }, Color.White.copy(alpha = .7f), style = Stroke(1.5f * u, cap = StrokeCap.Round))
            }
            drawCircle(accent.copy(alpha = .9f), 14f * u, Offset(cx, cy), style = Stroke(1.2f * u))
            for ((dx, dy) in listOf(1f to 0f, -1f to 0f, 0f to 1f, 0f to -1f))
                drawLine(Color.White.copy(alpha = .6f), Offset(cx + dx * 20 * u, cy + dy * 20 * u), Offset(cx + dx * 40 * u, cy + dy * 40 * u), u)
        }
    }
}

// MARK: Synthetic practice targets (clearly labelled, never presented as observations)

@Composable
fun MicroscopePracticeTarget(contrast: Float, modifier: Modifier = Modifier) {
    Canvas(modifier.fillMaxSize()) {
        fun tone(v: Float): Color { val t = ((v - .5f) * contrast + .5f).coerceIn(0f, 1f); return Color(t, t, t) }
        drawRect(tone(.9f))
        val cx = size.width / 2f
        val cy = size.height / 2f
        val s = min(size.width, size.height)
        // Concentric rings in the centre; finer bar triplets in a band above (vertical) and below (horizontal),
        // kept clear of the rings and inside the field stop.
        for (i in 1..8) drawCircle(tone(.2f), s * .032f * i, Offset(cx, cy), style = Stroke(s * .01f))
        val widths = List(4) { s * .024f / 1.35f.pow(it) }
        val band = widths.sumOf { (it * 7f).toDouble() }.toFloat() - widths.last() * 2f
        var x = cx - band / 2f
        for (w in widths) {
            for (b in 0 until 3) {
                drawRect(tone(.08f), Offset(x + b * 2 * w, cy - s * .31f - w * 3), Size(w, w * 3))
                drawRect(tone(.08f), Offset(x, cy + s * .29f + b * 2 * w), Size(w * 5, w))
            }
            x += w * 7
        }
    }
}

@Composable
fun TelescopePracticeTarget(modifier: Modifier = Modifier) {
    Canvas(modifier.fillMaxSize()) {
        drawRect(Color(0xFFE0E0E0))
        val c = Offset(size.width / 2f, size.height / 2f)
        val r = min(size.width, size.height) * .38f
        val spokes = 36
        for (i in 0 until spokes step 2) {
            drawArc(Color(0xFF1F1F1F), i * 360f / spokes, 360f / spokes, true, Offset(c.x - r, c.y - r), Size(2 * r, 2 * r))
        }
        drawCircle(Color(0xFF1F1F1F), r, c, style = Stroke(2.dp.toPx()))
    }
}

// MARK: Option menu (compact replacement for long lists of option buttons)

@Composable
fun <T> OptionMenu(options: List<Pair<T, String>>, selection: T, onSelect: (T) -> Unit) {
    val colors = LocalBrandColors.current
    var open by remember { mutableStateOf(false) }
    val label = options.firstOrNull { it.first == selection }?.second ?: ""
    Box {
        androidx.compose.material3.OutlinedButton(onClick = { open = true }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
            Text(label, modifier = Modifier.weight(1f), color = colors.text)
            GlyphIcon(Glyph.CHEVRON_DOWN, colors.secondaryText, size = 14.dp)
        }
        androidx.compose.material3.DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            options.forEach { (key, text) ->
                androidx.compose.material3.DropdownMenuItem(text = { Text(text) }, onClick = { onSelect(key); open = false })
            }
        }
    }
}
