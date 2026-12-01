package com.microastra.foundation

import android.content.Context
import android.provider.Settings
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Immutable
data class BrandColors(
    val dark: Boolean,
    val background: Color,
    val surface: Color,
    val elevated: Color,
    val text: Color,
    val secondaryText: Color,
    val micro: Color,
    val cosmic: Color,
    val lens: Color,
    val star: Color,
    val hairline: Color,
) {
    val aperture: Brush get() = Brush.linearGradient(listOf(micro, cosmic))
}

fun brandColors(dark: Boolean): BrandColors = if (dark) BrandColors(
    dark = true,
    background = Color(BrandPalette.ABYSS), surface = Color(BrandPalette.VOID), elevated = Color(BrandPalette.NEBULA),
    text = Color(BrandPalette.LUMEN), secondaryText = Color(BrandPalette.HAZE),
    micro = Color(BrandPalette.MICRO_DARK), cosmic = Color(BrandPalette.COSMIC_DARK),
    lens = Color(BrandPalette.LUMEN), star = Color(BrandPalette.LUMEN), hairline = Color(BrandPalette.HAIRLINE_DARK),
) else BrandColors(
    dark = false,
    background = Color(BrandPalette.MIST), surface = Color(BrandPalette.WHITE), elevated = Color(BrandPalette.WHITE),
    text = Color(BrandPalette.INK), secondaryText = Color(BrandPalette.SLATE),
    micro = Color(BrandPalette.MICRO_LIGHT), cosmic = Color(BrandPalette.COSMIC_LIGHT),
    lens = Color(BrandPalette.INK), star = Color(BrandPalette.COSMIC_LIGHT), hairline = Color(BrandPalette.HAIRLINE_LIGHT),
)

val LocalBrandColors = staticCompositionLocalOf { brandColors(true) }

/** True when decorative motion must be removed (system "Remove animations"). */
val LocalReduceMotion = staticCompositionLocalOf { false }

fun systemAnimatorScale(context: Context): Float =
    runCatching { Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) }.getOrDefault(1f)

private val BrandTypography = Typography().let { base ->
    base.copy(
        displaySmall = base.displaySmall.copy(fontWeight = FontWeight.Light, fontSize = 34.sp, letterSpacing = (-0.5).sp),
        headlineMedium = base.headlineMedium.copy(fontWeight = FontWeight.Light, letterSpacing = (-0.25).sp),
        titleLarge = base.titleLarge.copy(fontWeight = FontWeight.SemiBold, fontSize = 22.sp),
        labelMedium = base.labelMedium.copy(fontWeight = FontWeight.SemiBold, fontSize = 13.sp, letterSpacing = 1.2.sp),
    )
}

private val BrandShapes = Shapes(
    extraSmall = RoundedCornerShape(10.dp),
    small = RoundedCornerShape(16.dp),
    medium = RoundedCornerShape(20.dp),
    large = RoundedCornerShape(28.dp),
    extraLarge = RoundedCornerShape(28.dp),
)

val BrandLabel = TextStyle(fontWeight = FontWeight.SemiBold, fontSize = 13.sp, letterSpacing = 1.2.sp)

@Composable
fun MicroAstraTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    val context = LocalContext.current
    val scale = remember(context) { systemAnimatorScale(context) }
    val powerSave = remember(context) { runCatching { (context.getSystemService(Context.POWER_SERVICE) as android.os.PowerManager).isPowerSaveMode }.getOrDefault(false) }
    val colors = brandColors(dark)
    val scheme = if (dark) darkColorScheme(
        primary = colors.micro, onPrimary = Color(BrandPalette.ABYSS),
        secondary = colors.cosmic, onSecondary = Color(BrandPalette.ABYSS),
        background = colors.background, onBackground = colors.text,
        surface = colors.surface, onSurface = colors.text,
        surfaceVariant = colors.elevated, onSurfaceVariant = colors.secondaryText,
        outline = Color(0xFF737B8E), outlineVariant = colors.hairline,
    ) else lightColorScheme(
        primary = colors.micro, onPrimary = Color.White,
        secondary = colors.cosmic, onSecondary = Color.White,
        background = colors.background, onBackground = colors.text,
        surface = colors.surface, onSurface = colors.text,
        surfaceVariant = Color(0xFFEDEFF5), onSurfaceVariant = colors.secondaryText,
        outline = Color(0xFF737B8E), outlineVariant = colors.hairline,
    )
    CompositionLocalProvider(
        LocalBrandColors provides colors,
        // Decorative motion also stops in battery saver.
        LocalReduceMotion provides (MotionPolicy.reduced(scale) || powerSave),
    ) {
        MaterialTheme(colorScheme = scheme, typography = BrandTypography, shapes = BrandShapes, content = content)
    }
}
