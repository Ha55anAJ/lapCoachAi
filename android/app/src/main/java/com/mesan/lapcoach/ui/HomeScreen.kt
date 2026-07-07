// HomeScreen.kt — LapCoach Android
// Dash: brand row, stat tiles (sessions / best lap), recent-session cards, Record CTA.
package com.mesan.lapcoach.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.mesan.lapcoach.data.Session
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

@Composable
fun HomeScreen(
    sessions: List<Session>,
    onRecord: () -> Unit,
    onOpen: (Session) -> Unit,
) {
    val c = LapTheme.colors
    val fmt = SimpleDateFormat("MMM d · HH:mm", Locale.getDefault())
    val best = sessions.mapNotNull { s -> s.bestLapS.takeIf { it > 0 } }.minOrNull()

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(c.ink)
            .padding(18.dp)
    ) {
        // Brand row
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(
                modifier = Modifier
                    .size(38.dp)
                    .background(
                        Brush.linearGradient(listOf(c.accent, c.accentGlow)),
                        RoundedCornerShape(11.dp)
                    ),
                contentAlignment = Alignment.Center
            ) {
                Text("L", color = c.accentInk, fontWeight = FontWeight.Black, fontSize = 19.sp)
            }
            Spacer(Modifier.size(10.dp))
            Text("LapCoach", color = c.text, fontSize = 19.sp, fontWeight = FontWeight.ExtraBold)
            Text("AI", color = c.accent, fontSize = 19.sp, fontWeight = FontWeight.ExtraBold)
        }

        Spacer(Modifier.height(18.dp))

        // Stat tiles
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            LcCard(modifier = Modifier.weight(1f), padding = 12.dp) {
                Microlabel("Sessions")
                Spacer(Modifier.height(4.dp))
                Text(
                    "${sessions.size}", color = c.text, fontSize = 22.sp,
                    fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace
                )
            }
            LcCard(modifier = Modifier.weight(1f), padding = 12.dp) {
                Microlabel("Best lap")
                Spacer(Modifier.height(4.dp))
                Text(
                    best?.asLapTime() ?: "--:--", color = c.accent, fontSize = 22.sp,
                    fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace
                )
            }
        }

        Spacer(Modifier.height(18.dp))
        Microlabel("Recent sessions")
        Spacer(Modifier.height(8.dp))

        if (sessions.isEmpty()) {
            LcCard(padding = 22.dp) {
                Text("No sessions yet", color = c.text, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.height(4.dp))
                Text(
                    "Your first Free Ride starts the grid.",
                    color = c.muted, fontSize = 12.5.sp
                )
            }
            Spacer(Modifier.weight(1f))
        } else {
            LazyColumn(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                items(sessions, key = { it.id }) { s ->
                    LcCard(
                        modifier = Modifier.clickable { onOpen(s) },
                        padding = 13.dp
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                Text(s.trackName, color = c.text, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                                Text(
                                    "${fmt.format(Date(s.dateMillis))} · ${s.laps.size} laps · ${"%.2f".format(s.distanceM / 1000)} km",
                                    color = c.muted, fontSize = 10.5.sp, fontFamily = FontFamily.Monospace
                                )
                            }
                            if (s.bestLapS > 0) {
                                Text(
                                    s.bestLapS.asLapTime(), color = c.accent, fontSize = 15.sp,
                                    fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace
                                )
                            } else {
                                Pill("TRACE")
                            }
                        }
                    }
                }
            }
        }

        Spacer(Modifier.height(12.dp))

        // Voice lap coach toggle (parity with iOS): spoken lap times + delta vs best while riding.
        val context = androidx.compose.ui.platform.LocalContext.current
        val prefs = remember { context.getSharedPreferences("lapcoach", android.content.Context.MODE_PRIVATE) }
        var voiceCoach by remember { mutableStateOf(prefs.getBoolean("voiceCoach", false)) }
        LcCard(padding = 12.dp) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("Voice coach", color = c.text, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)
                    Text(
                        "Speaks each lap time and the gap to your best",
                        color = c.muted, fontSize = 11.sp
                    )
                }
                Switch(
                    checked = voiceCoach,
                    onCheckedChange = {
                        voiceCoach = it
                        prefs.edit().putBoolean("voiceCoach", it).apply()
                    },
                    colors = SwitchDefaults.colors(
                        checkedTrackColor = c.accent,
                        checkedThumbColor = c.accentInk,
                    )
                )
            }
        }

        Spacer(Modifier.height(10.dp))
        PrimaryButton("Start Free Ride") { onRecord() }
    }
}
