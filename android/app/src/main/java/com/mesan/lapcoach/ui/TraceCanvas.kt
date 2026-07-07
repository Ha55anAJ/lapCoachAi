// TraceCanvas.kt — LapCoach Android
// Map-free GPS trace rendering: equirectangular normalization onto the canvas (cos-scaled x so
// shapes keep their aspect), a live single-color trace for the HUD and a speed-tinted trace for
// the session detail (speedLo → speedMid → speedHi ramp, same stops as iOS SpeedColorRamp).
package com.mesan.lapcoach.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.unit.dp
import com.mesan.lapcoach.data.TracePt
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min

private fun normalize(lats: List<Double>, lons: List<Double>, size: Size, pad: Float = 18f): List<Offset> {
    if (lats.size < 2) return emptyList()
    val minLat = lats.min(); val maxLat = lats.max()
    val minLon = lons.min(); val maxLon = lons.max()
    val midLat = (minLat + maxLat) / 2
    val cosLat = cos(Math.toRadians(midLat))
    val spanX = max((maxLon - minLon) * cosLat, 1e-9)
    val spanY = max(maxLat - minLat, 1e-9)
    val scale = min((size.width - 2 * pad) / spanX.toFloat(), (size.height - 2 * pad) / spanY.toFloat())
    val cx = size.width / 2; val cy = size.height / 2
    return lats.indices.map { i ->
        val x = ((lons[i] - (minLon + maxLon) / 2) * cosLat).toFloat() * scale + cx
        val y = cy - ((lats[i] - midLat)).toFloat() * scale
        Offset(x, y)
    }
}

/** Live HUD trace: accent path + cyan "you are here" dot on a carbon card. */
@Composable
fun LiveTrace(coords: List<Pair<Double, Double>>, modifier: Modifier = Modifier) {
    val c = LapTheme.colors
    Canvas(
        modifier = modifier
            .background(c.carbon, RoundedCornerShape(15.dp))
            .border(1.dp, c.hairline, RoundedCornerShape(15.dp))
    ) {
        val pts = normalize(coords.map { it.first }, coords.map { it.second }, size)
        if (pts.size < 2) return@Canvas
        val path = Path().apply {
            moveTo(pts[0].x, pts[0].y)
            pts.drop(1).forEach { lineTo(it.x, it.y) }
        }
        drawPath(path, c.accent, style = Stroke(width = 8f, cap = StrokeCap.Round))
        drawCircle(c.live, radius = 14f, center = pts.last())
        drawCircle(Color.White, radius = 14f, center = pts.last(), style = Stroke(width = 5f))
    }
}

/** Session-detail trace: segments tinted by speed on the red→amber→green ramp. */
@Composable
fun SpeedTrace(points: List<TracePt>, modifier: Modifier = Modifier) {
    val c = LapTheme.colors
    Canvas(
        modifier = modifier
            .background(c.carbon, RoundedCornerShape(15.dp))
            .border(1.dp, c.hairline, RoundedCornerShape(15.dp))
    ) {
        val pts = normalize(points.map { it.lat }, points.map { it.lon }, size)
        if (pts.size < 2) return@Canvas
        val maxSpd = max(points.maxOf { it.spd }, 0.1)
        for (i in 1 until pts.size) {
            val f = (points[i].spd / maxSpd).coerceIn(0.0, 1.0).toFloat()
            val color = if (f < 0.5f) lerp(c.speedLo, c.speedMid, f * 2f)
            else lerp(c.speedMid, c.speedHi, (f - 0.5f) * 2f)
            drawLine(color, pts[i - 1], pts[i], strokeWidth = 9f, cap = StrokeCap.Round)
        }
    }
}
