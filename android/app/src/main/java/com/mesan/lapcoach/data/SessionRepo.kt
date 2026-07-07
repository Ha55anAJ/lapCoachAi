// SessionRepo.kt — LapCoach Android
// Local-first persistence: one JSON file per session under filesDir/sessions/. No DB, no cloud —
// matches the iOS app's local-first stance; a sync layer can be added on top later.
package com.mesan.lapcoach.data

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

data class LapRec(val n: Int, val timeS: Double)
data class TracePt(val t: Double, val lat: Double, val lon: Double, val spd: Double)

data class Session(
    val id: String = UUID.randomUUID().toString(),
    val dateMillis: Long,
    val trackName: String,
    val laps: List<LapRec>,
    val bestLapS: Double,
    val distanceM: Double,
    val points: List<TracePt>,
)

class SessionRepo(context: Context) {
    private val dir = File(context.filesDir, "sessions").apply { mkdirs() }

    fun save(s: Session) {
        val o = JSONObject().apply {
            put("id", s.id)
            put("date", s.dateMillis)
            put("trackName", s.trackName)
            put("bestLapS", s.bestLapS)
            put("distanceM", s.distanceM)
            put("laps", JSONArray().apply {
                s.laps.forEach { put(JSONObject().put("n", it.n).put("timeS", it.timeS)) }
            })
            put("points", JSONArray().apply {
                s.points.forEach {
                    put(JSONObject().put("t", it.t).put("lat", it.lat).put("lon", it.lon).put("spd", it.spd))
                }
            })
        }
        File(dir, "${s.id}.json").writeText(o.toString())
    }

    fun list(): List<Session> =
        (dir.listFiles { f -> f.extension == "json" } ?: emptyArray())
            .mapNotNull { runCatching { parse(it.readText()) }.getOrNull() }
            .sortedByDescending { it.dateMillis }

    fun delete(id: String) {
        File(dir, "$id.json").delete()
    }

    private fun parse(text: String): Session {
        val o = JSONObject(text)
        val laps = buildList {
            val arr = o.optJSONArray("laps") ?: JSONArray()
            for (i in 0 until arr.length()) {
                val l = arr.getJSONObject(i)
                add(LapRec(l.getInt("n"), l.getDouble("timeS")))
            }
        }
        val points = buildList {
            val arr = o.optJSONArray("points") ?: JSONArray()
            for (i in 0 until arr.length()) {
                val p = arr.getJSONObject(i)
                add(TracePt(p.getDouble("t"), p.getDouble("lat"), p.getDouble("lon"), p.getDouble("spd")))
            }
        }
        return Session(
            id = o.getString("id"),
            dateMillis = o.getLong("date"),
            trackName = o.optString("trackName", "Free Ride"),
            laps = laps,
            bestLapS = o.optDouble("bestLapS", 0.0),
            distanceM = o.optDouble("distanceM", 0.0),
            points = points,
        )
    }
}
