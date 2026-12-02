package com.microastra.foundation

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.border
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import kotlin.math.sqrt

/** Infinite 0..1 loop for decorative motion; frozen at [frozen] when motion is reduced. */
@Composable
fun rememberLoop(periodMs: Int, frozen: Float = 0f): State<Float> {
    val reduce = LocalReduceMotion.current
    if (reduce) return remember { androidx.compose.runtime.mutableFloatStateOf(frozen) }
    val transition = rememberInfiniteTransition(label = "loop")
    return transition.animateFloat(0f, 1f, infiniteRepeatable(tween(periodMs, easing = LinearEasing), RepeatMode.Restart), label = "loopValue")
}

private class DepthStar(val x: Float, val y: Float, val z: Float, val size: Float, val micro: Boolean)

/**
 * Decorative 3D depth field: points in a unit cube are projected with perspective and drift toward the viewer.
 * Abstract brand texture only; it never represents captured or reference imagery. Hidden from accessibility.
 */
@Composable
fun DepthField(modifier: Modifier = Modifier, count: Int = 140, intensity: Float = 1f) {
    val colors = LocalBrandColors.current
    val stars = remember(count) {
        val rnd = java.util.Random(20261201L) // deterministic layout
        List(count) { DepthStar(rnd.nextFloat() * 2f - 1f, rnd.nextFloat() * 2f - 1f, rnd.nextFloat(), 0.6f + rnd.nextFloat() * 1.4f, rnd.nextBoolean()) }
    }
    val t by rememberLoop(periodMs = 60_000, frozen = 0.35f)
    Canvas(modifier.fillMaxSize()) {
        val cx = size.width / 2f
        val cy = size.height * 0.38f
        val focal = size.minDimension * 0.9f
        val base = if (colors.dark) 1f else 0.55f
        for (s in stars) {
            var z = (s.z - t) % 1f
            if (z < 0f) z += 1f
            val depth = 0.08f + z * 1.6f
            val px = cx + s.x * focal / depth * 0.5f
            val py = cy + s.y * focal / depth * 0.5f
            if (px < 0f || px > size.width || py < 0f || py > size.height) continue
            val near = (1f - z).coerceIn(0f, 1f)
            val alpha = (near * near * 0.85f * base * intensity).coerceIn(0f, 1f)
            val tint = if (s.micro) colors.micro else colors.cosmic
            val c = if (near > 0.7f) tint else colors.star
            drawCircle(c.copy(alpha = alpha), s.size * (0.6f + near * 2.2f), Offset(px, py))
        }
    }
}

/** Ambient aperture halo: two slow, soft colour fields behind content. */
@Composable
fun ApertureHalo(modifier: Modifier = Modifier) {
    val colors = LocalBrandColors.current
    val t by rememberLoop(periodMs = 18_000, frozen = 0.25f)
    Canvas(modifier.fillMaxSize()) {
        val a = Math.toRadians((t * 360f).toDouble())
        val r = size.minDimension * 0.75f
        val k = if (colors.dark) 1f else 0.6f
        val m = Offset(size.width * (0.2f + 0.08f * kotlin.math.cos(a).toFloat()), size.height * (0.18f + 0.05f * kotlin.math.sin(a).toFloat()))
        val c = Offset(size.width * (0.85f - 0.08f * kotlin.math.cos(a).toFloat()), size.height * (0.42f - 0.05f * kotlin.math.sin(a).toFloat()))
        drawCircle(Brush.radialGradient(listOf(colors.micro.copy(alpha = 0.16f * k), Color.Transparent), m, r), r, m)
        drawCircle(Brush.radialGradient(listOf(colors.cosmic.copy(alpha = 0.18f * k), Color.Transparent), c, r), r, c)
    }
}

/**
 * 3D tilt: dragging rotates the content around X/Y with perspective and springs back on release.
 * Under reduced motion the content stays flat and the gesture is ignored.
 */
fun Modifier.tilt3D(maxDegrees: Float = 14f): Modifier = composed {
    val reduce = LocalReduceMotion.current
    if (reduce) return@composed this
    val scope = rememberCoroutineScope()
    val rx = remember { Animatable(0f) }
    val ry = remember { Animatable(0f) }
    this
        .pointerInput(Unit) {
            detectDragGestures(
                onDragEnd = { scope.launch { rx.animateTo(0f, spring(0.45f, 220f)) }; scope.launch { ry.animateTo(0f, spring(0.45f, 220f)) } },
                onDragCancel = { scope.launch { rx.snapTo(0f) }; scope.launch { ry.snapTo(0f) } },
            ) { change, drag ->
                change.consume()
                scope.launch { ry.snapTo((ry.value + drag.x / size.width * 40f).coerceIn(-maxDegrees, maxDegrees)) }
                scope.launch { rx.snapTo((rx.value - drag.y / size.height * 40f).coerceIn(-maxDegrees, maxDegrees)) }
            }
        }
        .graphicsLayer {
            rotationX = rx.value
            rotationY = ry.value
            cameraDistance = 14f * density
        }
}

/** Press feedback: a subtle scale-down with spring return, driven by the element's own interaction source. */
fun Modifier.pressScale(interaction: MutableInteractionSource): Modifier = composed {
    val reduce = LocalReduceMotion.current
    val pressed by interaction.collectIsPressedAsState()
    val target = if (pressed && !reduce) BrandMotion.PRESS_SCALE else 1f
    val s = remember { Animatable(1f) }
    androidx.compose.runtime.LaunchedEffect(target) { s.animateTo(target, spring(0.6f, 600f)) }
    graphicsLayer { scaleX = s.value; scaleY = s.value }
}

/** Glass panel: translucent elevated surface with a hairline aperture-gradient border. */
@Composable
fun GlassPanel(modifier: Modifier = Modifier, corner: Dp = 20.dp, accent: Boolean = false, content: @Composable BoxScope.() -> Unit) {
    val colors = LocalBrandColors.current
    val shape = RoundedCornerShape(corner)
    val border = if (accent) Brush.linearGradient(listOf(colors.micro.copy(alpha = 0.7f), colors.cosmic.copy(alpha = 0.7f)))
    else Brush.linearGradient(listOf(colors.hairline, colors.hairline))
    Box(
        modifier
            .clip(shape)
            .background(if (colors.dark) colors.elevated.copy(alpha = 0.78f) else colors.surface.copy(alpha = 0.92f))
            .border(1.dp, border, shape),
        content = content,
    )
}

/** Moving light band used for the "optical sweep" over text and cards. 0..1 position; null disables it. */
fun sweepBrush(position: Float, width: Float, highlight: Color): Brush {
    val start = -width + position * (width * 3f)
    return Brush.linearGradient(
        0f to Color.Transparent, 0.45f to Color.Transparent, 0.5f to highlight, 0.55f to Color.Transparent, 1f to Color.Transparent,
        start = Offset(start, 0f), end = Offset(start + width, width * 0.25f),
    )
}

internal fun hypot2(x: Float, y: Float) = sqrt(x * x + y * y)
