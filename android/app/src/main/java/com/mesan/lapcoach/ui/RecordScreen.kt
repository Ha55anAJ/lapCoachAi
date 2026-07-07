// RecordScreen.kt — LapCoach Android
// The live HUD, ported from the iOS LiveTelemetryView: REC pulse + GPS-accuracy pill band,
// giant cyan mono speed, metric band (LAP TIME / DIST / BEST), live trace, Finish/Discard.
// Dark-locked feel comes from the theme; the screen stays on while recording.
package com.mesan.lapcoach.ui

import android.app.Activity
import android.view.WindowManager
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.mesan.lapcoach.telemetry.RecordingEngine
import kotlin.math.roundToInt

@Composable
fun RecordScreen(onFinish: () -> Unit, onDiscard: () -> Unit) {
    val c = LapTheme.colors
    val state by RecordingEngine.state.collectAsState()

    // Keep the screen awake for the whole run (mirrors iOS isIdleTimerDisabled).
    val context = LocalContext.current
    DisposableEffect(Unit) {
        val window = (context as? Activity)?.window
        window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose { window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }
    }

    val pulse = rememberInfiniteTransition(label = "rec")
    val recAlpha by pulse.animateFloat(
        initialValue = 1f, targetValue = 0.35f,
        animationSpec = infiniteRepeatable(tween(850), RepeatMode.Reverse),
        label = "recAlpha"
    )

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(c.ink)
            .padding(18.dp)
    ) {
        // Top band: REC pulse + lap counter + GPS accuracy
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(
                Modifier
                    .size(9.dp)
                    .graphicsLayer { alpha = if (state.isRecording) recAlpha else 1f }
                    .background(if (state.isRecording) c.loss else c.muted, CircleShape)
            )
            Spacer(Modifier.size(7.dp))
            Text(
                if (state.isRecording) "REC" else "READY",
                color = if (state.isRecording) c.loss else c.muted,
                fontSize = 11.sp, fontWeight = FontWeight.Black, letterSpacing = 1.4.sp
            )
            if (state.laps > 0) {
                Spacer(Modifier.size(7.dp))
                Text(
                    "· LAP ${state.laps + 1}", color = c.muted,
                    fontSize = 11.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace
                )
            }
            Spacer(Modifier.weight(1f))
            val acc = state.gpsAccuracyM
            when {
                acc < 0 -> Pill("GPS…", PillKind.WARN)
                acc <= 8 -> Pill("±%.1fm".format(acc), PillKind.GAIN)
                acc <= 20 -> Pill("±%.1fm".format(acc), PillKind.WARN)
                else -> Pill("±%.1fm".format(acc), PillKind.LOSS)
            }
        }

        // Speed hero — the primary glanceable metric
        Column(
            modifier = Modifier.fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Text(
                "${(state.speedMps * 3.6).roundToInt()}",
                color = c.live, fontSize = 112.sp, fontWeight = FontWeight.ExtraBold,
                fontFamily = FontFamily.Monospace
            )
            Text(
                "KM/H", color = c.live, fontSize = 13.sp,
                fontWeight = FontWeight.Bold, letterSpacing = 1.6.sp
            )
        }

        Spacer(Modifier.height(14.dp))

        // Metric band
        LcCard(padding = 14.dp) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Metric(
                    if (state.laps > 0) "LAP TIME" else "ELAPSED",
                    state.lapTimeS.asLapTime(), c.text, Modifier.weight(1f)
                )
                Divider()
                Metric("DIST", "%.2f".format(state.distanceM / 1000), c.text, Modifier.weight(1f), unit = "km")
                if (state.laps > 0 && state.bestLapS > 0) {
                    // Live delta of the running lap vs session best — the glance that matters mid-lap.
                    val delta = state.lapTimeS - state.bestLapS
                    Divider()
                    Metric(
                        "Δ BEST", "%+.1f".format(delta),
                        if (delta <= 0) c.gain else c.loss, Modifier.weight(1f)
                    )
                }
                if (state.laps > 0) {
                    Divider()
                    Metric("BEST", state.bestLapS.asLapTime(), c.accent, Modifier.weight(1f))
                }
            }
        }

        Spacer(Modifier.height(14.dp))

        // Live trace
        LiveTrace(
            coords = state.coords,
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f)
        )

        if (!state.anchored) {
            Spacer(Modifier.height(10.dp))
            Text(
                "Start moving — the start/finish line drops where you begin.",
                color = c.muted, fontSize = 12.sp,
                modifier = Modifier.fillMaxWidth(),
                textAlign = androidx.compose.ui.text.style.TextAlign.Center
            )
        }

        Spacer(Modifier.height(14.dp))
        PrimaryButton("Finish & Save") { onFinish() }
        TextButton(onClick = onDiscard, modifier = Modifier.fillMaxWidth()) {
            Text("Discard", color = c.muted, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
private fun Metric(label: String, value: String, valueColor: androidx.compose.ui.graphics.Color,
                   modifier: Modifier = Modifier, unit: String? = null) {
    val c = LapTheme.colors
    Column(modifier = modifier, horizontalAlignment = Alignment.CenterHorizontally) {
        Microlabel(label)
        Spacer(Modifier.height(4.dp))
        Row(verticalAlignment = Alignment.Bottom) {
            Text(
                value, color = valueColor, fontSize = 20.sp,
                fontWeight = FontWeight.SemiBold, fontFamily = FontFamily.Monospace
            )
            if (unit != null) {
                Spacer(Modifier.size(3.dp))
                Text(unit, color = c.muted, fontSize = 10.sp)
            }
        }
    }
}

@Composable
private fun Divider() {
    Box(
        Modifier
            .size(width = 1.dp, height = 34.dp)
            .background(LapTheme.colors.hairline)
    )
}
