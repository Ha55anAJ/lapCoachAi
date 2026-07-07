// GpxBuilder.kt — LapCoach Android
// Pure GPX 1.1 document builder from a session's trace, parity with the iOS GPXBuilder: absolute
// ISO8601 timestamps from the session's wall-clock start + each point's relative t; XML-escaped name.
package com.mesan.lapcoach.data

import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

object GpxBuilder {
    fun document(trackName: String, points: List<TracePt>, startWallMillis: Long): String {
        val fmt = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply {
            timeZone = TimeZone.getTimeZone("UTC")
        }
        val trkpts = buildString {
            points.forEach { p ->
                val time = fmt.format(Date(startWallMillis + (p.t * 1000).toLong()))
                append("      <trkpt lat=\"${p.lat}\" lon=\"${p.lon}\">\n")
                append("        <time>$time</time>\n")
                append("      </trkpt>\n")
            }
        }
        return """
            |<?xml version="1.0" encoding="UTF-8"?>
            |<gpx version="1.1" creator="LapCoachAI" xmlns="http://www.topografix.com/GPX/1/1">
            |  <trk>
            |    <name>${escape(trackName)}</name>
            |    <trkseg>
            |$trkpts    </trkseg>
            |  </trk>
            |</gpx>
        """.trimMargin()
    }

    private fun escape(s: String) = s
        .replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
}
