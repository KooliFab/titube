package org.titube.designsystem

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.titube.core.AppearanceMode

object TiTubeRadius {
    val card = 16.dp
    val thumbnail = 14.dp
    val compactThumbnail = 10.dp
    val miniThumbnail = 10.dp
    val miniPlayer = 18.dp
    val control = 12.dp
    val badge = 6.dp
    val settingsIcon = 7.dp
}

object TiTubePalette {
    val AccentLight = Color(0xFF0A7366)
    val AccentDark = Color(0xFF59E0C2)

    val CanvasLight = Color(0xFFF2F2F7)
    val SurfaceLight = Color(0xFFFFFFFF)
    val SecondarySurfaceLight = Color(0xFFE9EAEE)

    val CanvasDarkGraphite = Color(0xFF0F1114)
    val SurfaceDarkGraphite = Color(0xFF1B1E22)
    val SecondarySurfaceDarkGraphite = Color(0xFF272B31)

    val CanvasDarkPureBlack = Color(0xFF000000)
    val SurfaceDarkPureBlack = Color(0xFF161618)
    val SecondarySurfaceDarkPureBlack = Color(0xFF252528)

    val HairlineDark = Color.White.copy(alpha = 0.09f)
    val HairlineLight = Color.Black.copy(alpha = 0.06f)

    val VideoTopScrim = Brush.verticalGradient(
        colors = listOf(Color.Black.copy(alpha = 0.68f), Color.Black.copy(alpha = 0.28f), Color.Transparent),
    )
    val VideoBottomScrim = Brush.verticalGradient(
        colors = listOf(Color.Transparent, Color.Black.copy(alpha = 0.32f), Color.Black.copy(alpha = 0.76f)),
    )
}

@Immutable
data class TiTubeExtendedColors(
    val isDark: Boolean,
    val pureBlack: Boolean,
    val canvas: Color,
    val surface: Color,
    val secondarySurface: Color,
    val hairline: Color,
    val accent: Color,
    val accentTint: Color,
)

val LocalTiTubeColors = staticCompositionLocalOf {
    TiTubeExtendedColors(
        isDark = true,
        pureBlack = false,
        canvas = TiTubePalette.CanvasDarkGraphite,
        surface = TiTubePalette.SurfaceDarkGraphite,
        secondarySurface = TiTubePalette.SecondarySurfaceDarkGraphite,
        hairline = TiTubePalette.HairlineDark,
        accent = TiTubePalette.AccentDark,
        accentTint = TiTubePalette.AccentDark.copy(alpha = 0.18f),
    )
}

enum class TiTubeLayoutMode {
    COMPACT,
    WIDE,
    ;

    val isWide: Boolean get() = this == WIDE
}

val LocalTiTubeLayoutMode = staticCompositionLocalOf { TiTubeLayoutMode.COMPACT }

private val TiTubeShapes = Shapes(
    small = RoundedCornerShape(TiTubeRadius.control),
    medium = RoundedCornerShape(TiTubeRadius.card),
    large = RoundedCornerShape(TiTubeRadius.miniPlayer),
)

private val TiTubeTypography = Typography(
    headlineSmall = TextStyle(fontSize = 22.sp, lineHeight = 28.sp, fontWeight = FontWeight.SemiBold),
    titleLarge = TextStyle(fontSize = 20.sp, lineHeight = 26.sp, fontWeight = FontWeight.SemiBold),
    titleMedium = TextStyle(fontSize = 16.sp, lineHeight = 22.sp, fontWeight = FontWeight.SemiBold),
    titleSmall = TextStyle(fontSize = 14.sp, lineHeight = 19.sp, fontWeight = FontWeight.Medium),
    bodyLarge = TextStyle(fontSize = 15.sp, lineHeight = 21.sp, fontWeight = FontWeight.Normal),
    bodyMedium = TextStyle(fontSize = 14.sp, lineHeight = 19.sp, fontWeight = FontWeight.Normal),
    bodySmall = TextStyle(fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.Normal),
    labelMedium = TextStyle(fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.Medium),
    labelSmall = TextStyle(fontSize = 11.sp, lineHeight = 14.sp, fontWeight = FontWeight.Medium),
)

@Composable
fun TiTubeTheme(
    appearanceMode: AppearanceMode = AppearanceMode.SYSTEM,
    pureBlackDarkMode: Boolean = false,
    layoutMode: TiTubeLayoutMode = TiTubeLayoutMode.COMPACT,
    content: @Composable () -> Unit,
) {
    val isDark = when (appearanceMode) {
        AppearanceMode.SYSTEM -> isSystemInDarkTheme()
        AppearanceMode.LIGHT -> false
        AppearanceMode.DARK -> true
    }

    val extended = if (isDark) {
        TiTubeExtendedColors(
            isDark = true,
            pureBlack = pureBlackDarkMode,
            canvas = if (pureBlackDarkMode) TiTubePalette.CanvasDarkPureBlack else TiTubePalette.CanvasDarkGraphite,
            surface = if (pureBlackDarkMode) TiTubePalette.SurfaceDarkPureBlack else TiTubePalette.SurfaceDarkGraphite,
            secondarySurface = if (pureBlackDarkMode) TiTubePalette.SecondarySurfaceDarkPureBlack else TiTubePalette.SecondarySurfaceDarkGraphite,
            hairline = TiTubePalette.HairlineDark,
            accent = TiTubePalette.AccentDark,
            accentTint = TiTubePalette.AccentDark.copy(alpha = 0.18f),
        )
    } else {
        TiTubeExtendedColors(
            isDark = false,
            pureBlack = false,
            canvas = TiTubePalette.CanvasLight,
            surface = TiTubePalette.SurfaceLight,
            secondarySurface = TiTubePalette.SecondarySurfaceLight,
            hairline = TiTubePalette.HairlineLight,
            accent = TiTubePalette.AccentLight,
            accentTint = TiTubePalette.AccentLight.copy(alpha = 0.12f),
        )
    }

    val colorScheme: ColorScheme = if (isDark) {
        darkColorScheme(
            primary = extended.accent,
            onPrimary = Color(0xFF04241E),
            primaryContainer = extended.accentTint,
            onPrimaryContainer = extended.accent,
            secondary = extended.accent,
            secondaryContainer = extended.accentTint,
            onSecondaryContainer = extended.accent,
            background = extended.canvas,
            onBackground = Color(0xFFF3F5F7),
            surface = extended.surface,
            onSurface = Color(0xFFF3F5F7),
            surfaceVariant = extended.secondarySurface,
            onSurfaceVariant = Color(0xFFA7B0B9),
            outline = extended.hairline,
            outlineVariant = extended.hairline,
            error = Color(0xFFFF6B6B),
        )
    } else {
        lightColorScheme(
            primary = extended.accent,
            onPrimary = Color.White,
            primaryContainer = extended.accentTint,
            onPrimaryContainer = extended.accent,
            secondary = extended.accent,
            secondaryContainer = extended.accentTint,
            onSecondaryContainer = extended.accent,
            background = extended.canvas,
            onBackground = Color(0xFF111417),
            surface = extended.surface,
            onSurface = Color(0xFF111417),
            surfaceVariant = extended.secondarySurface,
            onSurfaceVariant = Color(0xFF5D6670),
            outline = extended.hairline,
            outlineVariant = extended.hairline,
            error = Color(0xFFD93025),
        )
    }

    CompositionLocalProvider(
        LocalTiTubeColors provides extended,
        LocalTiTubeLayoutMode provides layoutMode,
    ) {
        MaterialTheme(
            colorScheme = colorScheme,
            shapes = TiTubeShapes,
            typography = TiTubeTypography,
            content = content,
        )
    }
}
