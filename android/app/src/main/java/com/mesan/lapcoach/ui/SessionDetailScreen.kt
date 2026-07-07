// SessionDetailScreen.kt — LapCoach Android
// Session hub: stat trio (best / laps / distance), speed-tinted trace, lap table with the
// best lap highlighted in accent — the Android sibling of the iOS SessionDetailView.
package com.mesan.lapcoach.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.mesan.lapcoach.data.GpxBuilder
import com.mesan.lapcoach.data.Session
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** Write the session's trace as GPX to cache and open the system share sheet (FileProvider). */
private fun shareGpx(context: android.content.Context, session: Session) {
    runCatching {
        val gpx = GpxBuilder.document(session.trackName, session.points, session.dateMillis)
        val dir = File(context.cacheDir, "gpx").apply { mkdirs() }
        val file = File(dir, "${session.trackName.replace('/', '-')}-${session.id.take(8)}.gpx")
        file.writeText(gpx)
        val uri = androidx.core.content.FileProvider.getUriForFile(
            context, "com.mesan.lapcoach.fileprovider", file
        )
        val send = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
            type = "application/gpx+xml"
            putExtra(android.content.Intent.EXTRA_STREAM, uri)
            addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        context.startActivity(android.content.Intent.createChooser(send, "Export GPX"))
    }
}

@Composable
fun SessionDetailScreen(session: Session, onBack: () -> Unit) {
    val c = LapTheme.colors
    val fmt = SimpleDateFormat("MMM d, yyyy · HH:mm", Locale.getDefault())

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(c.ink)
            .padding(18.dp)
    ) {
        val context = androidx.compose.ui.platform.LocalContext.current
        Row(verticalAlignment = Alignment.CenterVertically) {
            TextButton(onClick = onBack, contentPadding = androidx.compose.foundation.layout.PaddingValues(0.dp)) {
                Text("‹ Sessions", color = c.accent, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
            }
            Spacer(Modifier.weight(1f))
            if (session.points.isNotEmpty()) {
                TextButton(onClick = { shareGpx(context, session) }) {
                    Text("Export GPX", color = c.accent, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        }
        Microlabel(fmt.format(Date(session.dateMillis)))
        Text(session.trackName, color = c.text, fontSize = 22.sp, fontWeight = FontWeight.ExtraBold)

        Spacer(Modifier.height(12.dp))

        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            LcCard(modifier = Modifier.weight(1f), padding = 10.dp) {
                Microlabel("Best")
                Text(
                    session.bestLapS.asLapTime(), color = c.accent, fontSize = 17.sp,
                    fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace
                )
            }
            LcCard(modifier = Modifier.weight(1f), padding = 10.dp) {
                Microlabel("Laps")
                Text(
                    "${session.laps.size}", color = c.text, fontSize = 17.sp,
                    fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace
                )
            }
            LcCard(modifier = Modifier.weight(1f), padding = 10.dp) {
                Microlabel("Dist")
                Text(
                    "%.2f km".format(session.distanceM / 1000), color = c.text, fontSize = 17.sp,
                    fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace
                )
            }
        }

        Spacer(Modifier.height(12.dp))

        SpeedTrace(
            points = session.points,
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f)
        )

        Spacer(Modifier.height(12.dp))
        Microlabel("Laps")
        Spacer(Modifier.height(6.dp))

        if (session.laps.isEmpty()) {
            LcCard(padding = 16.dp) {
                Text("No clean laps — trace only.", color = c.muted, fontSize = 12.5.sp)
            }
        } else {
            LcCard(padding = 10.dp) {
                Row {
                    Microlabel("Lap", Modifier.weight(1f))
                    Microlabel("Time", Modifier.weight(1f))
                }
                Spacer(Modifier.height(6.dp))
                LazyColumn(modifier = Modifier.height(140.dp)) {
                    items(session.laps, key = { it.n }) { lap ->
                        val isBest = lap.timeS == session.bestLapS
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(vertical = 4.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text(
                                "${lap.n}", color = c.muted, fontSize = 12.sp,
                                fontFamily = FontFamily.Monospace, modifier = Modifier.weight(1f)
                            )
                            Row(modifier = Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically) {
                                Text(
                                    lap.timeS.asLapTime(),
                                    color = if (isBest) c.accent else c.text,
                                    fontSize = 12.sp, fontWeight = if (isBest) FontWeight.Bold else FontWeight.Normal,
                                    fontFamily = FontFamily.Monospace
                                )
                                if (isBest) {
                                    Spacer(Modifier.weight(1f))
                                    Pill("BEST", PillKind.GAIN)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
