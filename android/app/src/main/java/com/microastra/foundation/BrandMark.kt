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
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.lerp
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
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
 * Draws the Focal Eye mark: a cell, five rays, one lens and the star the rays focus on.
 * Every progress value runs 0..1 and the defaults draw the finished mark, so the launch can play the light path in order.
 * [glow] adds soft light behind the cell and star. [photon] in 0..1 draws a point of light travelling along the
 * axis from cell to star (decorative idle motion; pass a negative value, or freeze it, when motion is reduced).
 */
fun DrawScope.drawFocalEye(
    colors: BrandColors,
    cell: Float = 1f,
    near: Float = 1f,
    lens: Float = 1f,
    far: Float = 1f,
    star: Float = 1f,
    glow: Float = 0f,
    photon: Float = -1f,
) {
    val g = BrandGeometry
    // The mark is 100 units wide and 56 tall (y 22..78), so it fits square and wide canvases alike.
    val u = minOf(size.width / 100f, size.height / 56f)
    val origin = Offset((size.width - 100f * u) / 2f, (size.height - 100f * u) / 2f)
    fun p(x: Float, y: Float) = origin + Offset(x * u, y * u)
    val cellC = p(g.CELL_X, g.AXIS_Y)
    val starC = p(g.STAR_X, g.AXIS_Y)

    if (glow > 0f) {
        drawCircle(Brush.radialGradient(listOf(colors.micro.copy(alpha = 0.35f * glow * cell), Color.Transparent), cellC, 14f * u), 14f * u, cellC)
        drawCircle(Brush.radialGradient(listOf(colors.cosmic.copy(alpha = 0.45f * glow * star), Color.Transparent), starC, 16f * u), 16f * u, starC)
    }
    // Lens glass: the overlap of two equal circles, opening vertically from the axis.
    val lensPath = Path().apply {
        val r = g.LENS_RADIUS
        val off = r - g.LENS_T
        val half = Math.toDegrees(kotlin.math.asin((g.LENS_H / r).toDouble())).toFloat()
        val right = Rect(p(g.LENS_X - off - r, g.AXIS_Y - r), Size(2f * r * u, 2f * r * u))
        val left = Rect(p(g.LENS_X + off - r, g.AXIS_Y - r), Size(2f * r * u, 2f * r * u))
        arcTo(right, -half, 2f * half, forceMoveTo = true)
        arcTo(left, 180f - half, 2f * half, forceMoveTo = false)
        close()
    }
    val lensOpen = lens.coerceIn(0f, 1f)
    if (lensOpen > 0f) {
        scale(1f, lensOpen, p(g.LENS_X, g.AXIS_Y)) { drawPath(lensPath, colors.cosmic.copy(alpha = g.LENS_FILL * lensOpen)) }
    }
    // Rays grow from the cell to the lens, then from the lens to the focus.
    val rayW = g.RAY_W * u
    for (o in g.RAY_OFFSETS) {
        val hit = p(g.LENS_X, g.AXIS_Y + o)
        if (near > 0f) drawLine(colors.micro, cellC, lerp(cellC, hit, near.coerceIn(0f, 1f)), rayW, StrokeCap.Round)
        if (far > 0f) drawLine(colors.cosmic, hit, lerp(hit, starC, far.coerceIn(0f, 1f)), rayW, StrokeCap.Round)
    }
    if (lensOpen > 0f) {
        scale(1f, lensOpen, p(g.LENS_X, g.AXIS_Y)) {
            drawPath(lensPath, colors.lens.copy(alpha = lensOpen), style = Stroke(g.LENS_W * u, join = StrokeJoin.Round))
        }
    }
    // Cell: membrane and nucleus, with a slight overshoot as it appears.
    if (cell > 0f) {
        val pop = cell * (if (cell < 1f) 1f + 0.2f * sin(cell * Math.PI).toFloat() else 1f)
        drawCircle(colors.micro, g.CELL_R * u * pop, cellC, style = Stroke(g.CELL_W * u))
        drawCircle(colors.micro, g.NUCLEUS_R * u * pop, cellC)
    }
    // Photon: a point of light running along the axis.
    if (photon in 0f..1f && far >= 1f) {
        val at = lerp(cellC, starC, photon)
        val tint = if (photon < (g.LENS_X - g.CELL_X) / (g.STAR_X - g.CELL_X)) colors.micro else colors.cosmic
        drawCircle(Brush.radialGradient(listOf(Color.White.copy(alpha = 0.9f), tint.copy(alpha = 0.5f), Color.Transparent), at, 3.2f * u), 3.2f * u, at)
    }
    // Focal star ignites with a slight overshoot.
    if (star > 0f) {
        val s = star * (if (star < 1f) 1f + 0.25f * sin(star * Math.PI).toFloat() else 1f)
        val path = Path()
        val dirs = listOf(0f to -1f, 0.7071f to -0.7071f, 1f to 0f, 0.7071f to 0.7071f, 0f to 1f, -0.7071f to 0.7071f, -1f to 0f, -0.7071f to -0.7071f)
        dirs.forEachIndexed { i, (dx, dy) ->
            val r = (if (i % 2 == 0) g.STAR_ARM else g.STAR_INNER) * s
            val pt = p(g.STAR_X + dx * r, g.AXIS_Y + dy * r)
            if (i == 0) path.moveTo(pt.x, pt.y) else path.lineTo(pt.x, pt.y)
        }
        path.close()
        drawPath(path, colors.star.copy(alpha = star.coerceIn(0f, 1f)))
    }
}

@Composable
fun FocalEyeMark(size: Dp, modifier: Modifier = Modifier, colors: BrandColors = LocalBrandColors.current, glow: Float = 0f) {
    Canvas(modifier.size(size).semantics { contentDescription = "MicroAstra logo" }) {
        drawFocalEye(colors, glow = glow)
    }
}

/** Horizontal lockup: mark + two-weight wordmark (Micro light, Astra bold). Read as one element by screen readers. */
@Composable
fun BrandLockup(markSize: Dp = 32.dp, fontSize: TextUnit = 22.sp, modifier: Modifier = Modifier) {
    val colors = LocalBrandColors.current
    Row(modifier.clearAndSetSemantics { contentDescription = "MicroAstra" }, verticalAlignment = Alignment.CenterVertically) {
        Canvas(Modifier.size(markSize)) { drawFocalEye(colors) }
        Spacer(Modifier.width(8.dp))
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
