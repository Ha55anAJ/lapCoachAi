// Theme.kt — LapCoach Android
// Port of the iOS Theme design system (DesignSystem/Theme.swift): identical palette in dark
// and light, papaya reserved for actions, cyan for live instrument data, monospace for all
// telemetry numbers. Components: LcCard, Pill, PrimaryButton, Microlabel.
package com.mesan.lapcoach.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

// MARK: Palette (verbatim from the approved design tokens)

data class LapColors(
    val ink: Color,        // app background
    val carbon: Color,     // cards / bars
    val elevated: Color,   // chips / inset fills
    val hairline: Color,   // borders / dividers
    val text: Color,
    val muted: Color,
    val faint: Color,
    val accent: Color,     // papaya — actions & "your line"
    val accentInk: Color,  // text/glyphs on accent
    val accentGlow: Color,
    val live: Color,       // cyan — live telemetry
    val ideal: Color,      // ghost ideal-line
    val track: Color,      // track ribbon fill
    val gain: Color,
    val loss: Color,
    val warn: Color,
    val speedLo: Color,
    val speedMid: Color,
    val speedHi: Color,
)

val DarkLapColors = LapColors(
    ink = Color(0xFF0A0D12), carbon = Color(0xFF131A23), elevated = Color(0xFF1B2430),
    hairline = Color(0xFF29333F), text = Color(0xFFEDF2F8), muted = Color(0xFF8A97A8),
    faint = Color(0xFF5C6676), accent = Color(0xFFFF5A1F), accentInk = Color(0xFF0A0D12),
    accentGlow = Color(0xFFFF8A3D), live = Color(0xFF22D3EE), ideal = Color(0xFFEAF2FF),
    track = Color(0xFF232C38), gain = Color(0xFF22C55E), loss = Color(0xFFFB5B6B),
    warn = Color(0xFFF5A524), speedLo = Color(0xFFFF3B30), speedMid = Color(0xFFFFB020),
    speedHi = Color(0xFF2FD16B),
)

val LightLapColors = LapColors(
    ink = Color(0xFFEDF1F6), carbon = Color(0xFFFFFFFF), elevated = Color(0xFFF3F6FA),
    hairline = Color(0xFFDCE3EC), text = Color(0xFF0D141C), muted = Color(0xFF586576),
    faint = Color(0xFF93A0B2), accent = Color(0xFFEA4B14), accentInk = Color(0xFFFFFFFF),
    accentGlow = Color(0xFFFF8A3D), live = Color(0xFF0C8FAC), ideal = Color(0xFF1D2A3A),
    track = Color(0xFFD6DEE8), gain = Color(0xFF22C55E), loss = Color(0xFFFB5B6B),
    warn = Color(0xFFF5A524), speedLo = Color(0xFFFF3B30), speedMid = Color(0xFFFFB020),
    speedHi = Color(0xFF2FD16B),
)

val LocalLapColors = staticCompositionLocalOf { DarkLapColors }

object LapTheme {
    val colors: LapColors
        @Composable @ReadOnlyComposable get() = LocalLapColors.current
}

@Composable
fun LapCoachTheme(darkTheme: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    val c = if (darkTheme) DarkLapColors else LightLapColors
    val scheme = if (darkTheme) {
        darkColorScheme(
            primary = c.accent, onPrimary = c.accentInk,
            background = c.ink, onBackground = c.text,
            surface = c.carbon, onSurface = c.text,
            secondary = c.live, outline = c.hairline,
        )
    } else {
        lightColorScheme(
            primary = c.accent, onPrimary = c.accentInk,
            background = c.ink, onBackground = c.text,
            surface = c.carbon, onSurface = c.text,
            secondary = c.live, outline = c.hairline,
        )
    }
    CompositionLocalProvider(LocalLapColors provides c) {
        MaterialTheme(colorScheme = scheme, content = content)
    }
}

// MARK: Components

/** Standard card surface: carbon fill, hairline border, 15dp radius (iOS .lcCard()). */
@Composable
fun LcCard(
    modifier: Modifier = Modifier,
    padding: Dp = 12.dp,
    content: @Composable ColumnScope.() -> Unit
) {
    val c = LapTheme.colors
    val shape = RoundedCornerShape(15.dp)
    Column(
        modifier = modifier
            .fillMaxWidth()
            .background(c.carbon, shape)
            .border(1.dp, c.hairline, shape)
            .padding(padding),
        content = content
    )
}

enum class PillKind { NEUTRAL, LIVE, GAIN, LOSS, WARN }

/** Compact mono status tag (iOS Pill). */
@Composable
fun Pill(text: String, kind: PillKind = PillKind.NEUTRAL) {
    val c = LapTheme.colors
    val fg = when (kind) {
        PillKind.NEUTRAL -> c.muted
        PillKind.LIVE -> c.live
        PillKind.GAIN -> c.gain
        PillKind.LOSS -> c.loss
        PillKind.WARN -> c.warn
    }
    val bg = when (kind) {
        PillKind.NEUTRAL -> c.elevated
        PillKind.LIVE -> c.live.copy(alpha = 0.12f)
        PillKind.GAIN -> c.gain.copy(alpha = 0.13f)
        PillKind.LOSS -> c.loss.copy(alpha = 0.13f)
        PillKind.WARN -> c.warn.copy(alpha = 0.14f)
    }
    Text(
        text = text,
        color = fg,
        fontSize = 9.5.sp,
        fontWeight = FontWeight.Bold,
        fontFamily = FontFamily.Monospace,
        modifier = Modifier
            .background(bg, RoundedCornerShape(6.dp))
            .padding(horizontal = 7.dp, vertical = 5.dp)
    )
}

/** Primary action: papaya gradient, heavy text (iOS PrimaryButtonStyle). */
@Composable
fun PrimaryButton(text: String, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val c = LapTheme.colors
    val shape = RoundedCornerShape(14.dp)
    Box(
        modifier = modifier
            .fillMaxWidth()
            .background(Brush.linearGradient(listOf(c.accent, Color(0xFFFF7A37))), shape)
            .clickable(onClick = onClick)
            .padding(vertical = 14.dp),
        contentAlignment = Alignment.Center
    ) {
        Text(text, color = c.accentInk, fontSize = 16.sp, fontWeight = FontWeight.ExtraBold)
    }
}

/** Uppercase micro-label: 9.5sp bold, wide tracking, muted (iOS .microlabel()). */
@Composable
fun Microlabel(text: String, modifier: Modifier = Modifier, align: TextAlign = TextAlign.Start) {
    Text(
        text = text.uppercase(),
        color = LapTheme.colors.muted,
        fontSize = 9.5.sp,
        fontWeight = FontWeight.Bold,
        letterSpacing = 1.5.sp,
        textAlign = align,
        modifier = modifier
    )
}

/** Lap-time formatting shared by phone + car UIs: "41.82" under a minute, else "1:23.45". */
fun Double.asLapTime(): String {
    if (this <= 0) return "--:--"
    return if (this >= 60) {
        val m = (this / 60).toInt()
        String.format("%d:%05.2f", m, this % 60)
    } else {
        String.format("%.2f", this)
    }
}
