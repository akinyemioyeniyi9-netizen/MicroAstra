package com.microastra.foundation

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/**
 * Animated launch: aperture convergence -> graduated scale -> focal-star ignition -> optical sweep -> wordmark.
 * The system splash (Theme.MicroAstra.Launch) hands over on the same Abyss background, so there is no flash.
 * Tap anywhere or "Skip" to continue immediately. Not shown at all when motion is reduced.
 */
@Composable
fun LaunchSequence(onFinished: () -> Unit) {
    val colors = brandColors(dark = true) // launch is always on Abyss, matching the system splash
    val clock = remember { Animatable(0f) }
    LaunchedEffect(Unit) {
        clock.animateTo(BrandMotion.LAUNCH_TOTAL_MS.toFloat(), tween(BrandMotion.LAUNCH_TOTAL_MS, easing = LinearEasing))
        onFinished()
    }
    val f = LaunchTimeline.frame(clock.value)
    Box(
        Modifier
            .fillMaxSize()
            .background(colors.background)
            .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null, onClickLabel = "Skip introduction") { onFinished() }
            .semantics { contentDescription = "MicroAstra. From the microscopic to the cosmic." },
        contentAlignment = Alignment.Center,
    ) {
        androidx.compose.runtime.CompositionLocalProvider(LocalBrandColors provides colors) {
            DepthField(intensity = f.wordmark * 0.8f)
        }
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Canvas(Modifier.size(168.dp).graphicsLayer { val s = 1.25f - 0.25f * f.aperture; scaleX = s; scaleY = s }) {
                drawApertureStar(colors, f.aperture, f.ticks, f.star, glow = f.star)
                // Optical sweep across the mark.
                if (f.sweep in 0.001f..0.999f) drawRect(sweepBrush(f.sweep, size.width, Color.White.copy(alpha = 0.35f)))
            }
            Spacer(Modifier.height(28.dp))
            Text(
                buildAnnotatedString {
                    withStyle(SpanStyle(fontWeight = FontWeight.Light)) { append("Micro") }
                    withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append("Astra") }
                },
                color = colors.text, fontSize = 36.sp, letterSpacing = 1.sp,
                modifier = Modifier
                    .graphicsLayer { alpha = f.wordmark; translationY = (1f - f.wordmark) * 24f * density }
                    .drawWithContent {
                        drawContent()
                        if (f.sweep in 0.001f..0.999f) drawRect(sweepBrush(f.sweep, size.width, colors.micro.copy(alpha = 0.55f)))
                    },
            )
            Spacer(Modifier.height(10.dp))
            Text(
                "FROM THE MICROSCOPIC TO THE COSMIC",
                color = colors.secondaryText, style = BrandLabel,
                modifier = Modifier.graphicsLayer { alpha = (f.wordmark * 1.4f - 0.4f).coerceIn(0f, 1f) },
            )
        }
        TextButton(
            onClick = onFinished,
            modifier = Modifier.align(Alignment.BottomCenter).safeDrawingPadding().padding(bottom = 16.dp).heightIn(min = 48.dp),
        ) { Text("Skip", color = colors.secondaryText) }
    }
}
