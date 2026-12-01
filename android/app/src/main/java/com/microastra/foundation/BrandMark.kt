package com.microastra.foundation

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.cos
import kotlin.math.sin

/**
 * Draws the Aperture Star mark. Every progress value runs 0..1; the defaults draw the finished mark.
 * [spin] adds an idle counter-rotation of the two arcs in degrees (decorative, disabled under reduced motion).
 */
fun DrawScope.drawApertureStar(
    colors: BrandColors,
    aperture: Float = 1f,
    ticks: Float = 1f,
    star: Float = 1f,
    glow: Float = 0f,
    spin: Float = 0f,
) {
    val u = size.minDimension / 100f
    val origin = Offset((size.width - 100f * u) / 2f, (size.height - 100f * u) / 2f)
    fun p(angle: Float, radius: Float): Offset {
        val a = Math.toRadians(angle.toDouble())
        return origin + Offset((50f + radius * cos(a).toFloat()) * u, (50f + radius * sin(a).toFloat()) * u)
    }
    val center = origin + Offset(50f * u, 50f * u)
    val ringTopLeft = origin + Offset((50f - BrandGeometry.RING_R) * u, (50f - BrandGeometry.RING_R) * u)
    val ringSize = Size(BrandGeometry.RING_R * 2f * u, BrandGeometry.RING_R * 2f * u)
    val stroke = Stroke(width = BrandGeometry.RING_W * u, cap = StrokeCap.Round)

    if (glow > 0f) {
        drawCircle(
            Brush.radialGradient(listOf(colors.cosmic.copy(alpha = 0.28f * glow), colors.micro.copy(alpha = 0.10f * glow), Color.Transparent), center, 48f * u),
            radius = 48f * u, center = center,
        )
    }
    // Aperture convergence: arcs swing in from opposite sides and grow to full sweep.
    val swing = (1f - aperture) * 140f
    val sweep = BrandGeometry.ARC_SWEEP * (0.35f + 0.65f * aperture)
    val arcAlpha = aperture.coerceIn(0f, 1f)
    if (arcAlpha > 0f) {
        drawArc(colors.micro.copy(alpha = arcAlpha), BrandGeometry.MICRO_START - swing + spin, sweep, false, ringTopLeft, ringSize, style = stroke)
        drawArc(colors.cosmic.copy(alpha = arcAlpha), BrandGeometry.COSMIC_START + swing - spin, sweep, false, ringTopLeft, ringSize, style = stroke)
    }
    // Graduated scale: ticks appear one after another, small to large.
    val tickStroke = BrandGeometry.TICK_W * u
    BrandGeometry.TICK_ANGLES.forEachIndexed { i, angle ->
        val local = ((ticks * 5f) - i).coerceIn(0f, 1f)
        if (local > 0f) {
            val length = BrandGeometry.TICK_LENGTHS[i] * local
            drawLine(colors.ticks.copy(alpha = local), p(angle, BrandGeometry.TICK_OUTER), p(angle, BrandGeometry.TICK_OUTER - length), tickStroke, StrokeCap.Round)
        }
    }
    // Focal star ignites with a slight overshoot.
    if (star > 0f) {
        val overshoot = if (star < 1f) 1f + 0.18f * sin(star * Math.PI).toFloat() else 1f
        scale(star * overshoot, center) {
            val path = Path()
            for (i in 0 until 8) {
                val pt = p(-90f + i * 45f, if (i % 2 == 0) BrandGeometry.STAR_ARM else BrandGeometry.STAR_INNER)
                if (i == 0) path.moveTo(pt.x, pt.y) else path.lineTo(pt.x, pt.y)
            }
            path.close()
            drawPath(path, colors.star.copy(alpha = star.coerceIn(0f, 1f)))
        }
        drawCircle(colors.micro.copy(alpha = star.coerceIn(0f, 1f)), BrandGeometry.DOT_R * u * star, p(BrandGeometry.DOT_ANGLE, BrandGeometry.RING_R))
    }
}

@Composable
fun ApertureStarMark(size: Dp, modifier: Modifier = Modifier, colors: BrandColors = LocalBrandColors.current, glow: Float = 0f, spin: Float = 0f) {
    Canvas(modifier.size(size).semantics { contentDescription = "MicroAstra logo" }) {
        drawApertureStar(colors, glow = glow, spin = spin)
    }
}

/** Horizontal lockup: mark + two-weight wordmark (Micro light, Astra bold). Read as one element by screen readers. */
@Composable
fun BrandLockup(markSize: Dp = 32.dp, fontSize: TextUnit = 22.sp, modifier: Modifier = Modifier) {
    val colors = LocalBrandColors.current
    Row(modifier.clearAndSetSemantics { contentDescription = "MicroAstra" }, verticalAlignment = Alignment.CenterVertically) {
        Canvas(Modifier.size(markSize)) { drawApertureStar(colors) }
        Spacer(Modifier.width(10.dp))
        Text(
            buildAnnotatedString {
                withStyle(SpanStyle(fontWeight = FontWeight.Light)) { append("Micro") }
                withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append("Astra") }
            },
            color = colors.text, fontSize = fontSize, letterSpacing = 0.5.sp,
        )
    }
}

/** Decorative instrument glyphs drawn in brand geometry (not depictions of real observations). */
fun DrawScope.drawMicroscopeGlyph(color: Color, accent: Color, phase: Float) {
    val c = center
    val r = size.minDimension / 2f
    drawCircle(color.copy(alpha = 0.9f), r * 0.86f, c, style = Stroke(r * 0.08f))
    drawCircle(color.copy(alpha = 0.35f), r * 0.58f, c, style = Stroke(r * 0.04f))
    // Abstract cell-like particles orbiting slowly.
    for (i in 0 until 5) {
        val a = Math.toRadians((i * 72f + phase * 360f).toDouble())
        val rr = r * (0.22f + 0.07f * (i % 3))
        drawCircle(accent.copy(alpha = 0.55f + 0.09f * i), r * (0.07f + 0.02f * (i % 2)), c + Offset(rr * cos(a).toFloat(), rr * sin(a).toFloat()))
    }
}

fun DrawScope.drawTelescopeGlyph(color: Color, accent: Color, phase: Float) {
    val c = center
    val r = size.minDimension / 2f
    drawCircle(color.copy(alpha = 0.9f), r * 0.86f, c, style = Stroke(r * 0.08f))
    rotate(phase * 360f, c) {
        drawArc(accent.copy(alpha = 0.6f), 200f, 120f, false, c - Offset(r * 0.6f, r * 0.6f), Size(r * 1.2f, r * 1.2f), style = Stroke(r * 0.05f, cap = StrokeCap.Round))
    }
    val path = Path()
    for (i in 0 until 8) {
        val a = Math.toRadians((-90f + i * 45f).toDouble())
        val rr = if (i % 2 == 0) r * 0.36f else r * 0.07f
        val pt = c + Offset(rr * cos(a).toFloat(), rr * sin(a).toFloat())
        if (i == 0) path.moveTo(pt.x, pt.y) else path.lineTo(pt.x, pt.y)
    }
    path.close()
    drawPath(path, accent)
}
