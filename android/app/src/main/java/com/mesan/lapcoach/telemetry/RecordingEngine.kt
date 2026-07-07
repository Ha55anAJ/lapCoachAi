// RecordingEngine.kt — LapCoach Android
// Singleton recording brain: consumes fixes from RecordingService, runs the Free Ride
// auto-anchor + LapTimingEngine, accumulates the odometer/trace, and publishes RecordingState
// for the phone HUD and the Android Auto screen. Mirrors the iOS SessionViewModel behavior:
// the start/finish gate is planted at the first moving fix, perpendicular to the course.
package com.mesan.lapcoach.telemetry

import android.content.Context
import android.location.Location
import android.os.SystemClock
import com.mesan.lapcoach.data.LapRec
import com.mesan.lapcoach.data.Session
import com.mesan.lapcoach.data.SessionRepo
import com.mesan.lapcoach.data.TracePt
import com.mesan.lapcoach.timing.GateGeometry
import com.mesan.lapcoach.timing.GateLine
import com.mesan.lapcoach.timing.GpsFix
import com.mesan.lapcoach.timing.LapTimingEngine
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

data class RecordingState(
    val isRecording: Boolean = false,
    val anchored: Boolean = false,        // start/finish gate planted
    val speedMps: Double = 0.0,
    val gpsAccuracyM: Double = -1.0,
    val lapTimeS: Double = 0.0,
    val lastLapS: Double = 0.0,
    val bestLapS: Double = 0.0,
    val laps: Int = 0,
    val distanceM: Double = 0.0,
    val coords: List<Pair<Double, Double>> = emptyList(),   // lat, lon
)

object RecordingEngine {
    private val _state = MutableStateFlow(RecordingState())
    val state: StateFlow<RecordingState> = _state

    /** Fired on each completed lap: (number, lapTimeS, previousBestS — best BEFORE this lap, 0 = none).
     *  Set by RecordingService (voice coach + haptics); mirrors iOS recordingDidCompleteLap. */
    var onLapCompleted: ((Int, Double, Double) -> Unit)? = null

    // Free Ride anchor threshold (m/s). Matches the engine's minCrossingSpeed (3 m/s) so the
    // segment right after planting also PASSES the crossing speed gate — the out-lap boundary
    // fires immediately and the first full loop counts as lap 1 (anchoring slower would
    // silently push lap 1 out by a whole loop).
    private const val ANCHOR_SPEED = 3.0
    private const val GATE_WIDTH_M = 12.0
    private const val MAX_TRACE_POINTS = 20_000

    private var engine: LapTimingEngine? = null
    private var sessionStartT = 0.0
    private var lapStartT: Double? = null
    private var lastLat: Double? = null
    private var lastLon: Double? = null
    private var distanceM = 0.0
    private var lapRecs = mutableListOf<LapRec>()
    private var points = mutableListOf<TracePt>()
    private var coords = mutableListOf<Pair<Double, Double>>()
    private var peakAccelG = 0.0
    private var startWallMillis = 0L

    private fun now(): Double = SystemClock.elapsedRealtimeNanos() / 1e9

    fun start() {
        engine = null
        sessionStartT = now()
        lapStartT = null
        lastLat = null; lastLon = null
        distanceM = 0.0
        lapRecs = mutableListOf()
        points = mutableListOf()
        coords = mutableListOf()
        peakAccelG = 0.0
        startWallMillis = System.currentTimeMillis()
        _state.value = RecordingState(isRecording = true)
    }

    fun onLocation(loc: Location) {
        if (!_state.value.isRecording) return
        val t = loc.elapsedRealtimeNanos / 1e9
        val speed = if (loc.hasSpeed()) loc.speed.toDouble() else -1.0
        val acc = if (loc.hasAccuracy()) loc.accuracy.toDouble() else -1.0

        // Odometer from consecutive fixes (equirectangular, same math as iOS).
        val pLat = lastLat; val pLon = lastLon
        if (pLat != null && pLon != null) {
            distanceM += GateGeometry.distanceMeters(pLat, pLon, loc.latitude, loc.longitude)
        }
        lastLat = loc.latitude; lastLon = loc.longitude

        if (points.size < MAX_TRACE_POINTS) {
            points.add(TracePt(t - sessionStartT, loc.latitude, loc.longitude, speed))
            coords.add(Pair(loc.latitude, loc.longitude))
        }

        // Free Ride auto-anchor: plant a perpendicular gate at the first moving fix, then feed
        // that same fix as the engine's reference so the next segment forms the out-lap crossing.
        if (engine == null && speed > ANCHOR_SPEED && loc.hasBearing()) {
            val course = loc.bearing.toDouble()
            val e = GateGeometry.gateEndpoints(loc.latitude, loc.longitude, course, GATE_WIDTH_M)
            val gate = GateLine(e[0], e[1], e[2], e[3], expectedBearing = course)
            engine = LapTimingEngine(gate).also {
                it.ingest(GpsFix(t, loc.latitude, loc.longitude, speed, acc))
            }
        } else {
            engine?.ingest(GpsFix(t, loc.latitude, loc.longitude, speed, acc))?.let { crossing ->
                if (crossing.isOutLap) {
                    lapStartT = crossing.sessionTime
                } else {
                    val start = lapStartT ?: crossing.sessionTime
                    val lapTime = crossing.sessionTime - start
                    val previousBest = lapRecs.minOfOrNull { it.timeS } ?: 0.0
                    lapRecs.add(LapRec(crossing.lapNumber, lapTime))
                    lapStartT = crossing.sessionTime
                    onLapCompleted?.invoke(crossing.lapNumber, lapTime, previousBest)
                }
            }
        }

        val best = lapRecs.minOfOrNull { it.timeS } ?: 0.0
        val speedAcc = if (loc.hasSpeedAccuracy()) loc.speedAccuracyMetersPerSecond.toDouble() else -1.0
        _state.value = _state.value.copy(
            anchored = engine != null,
            speedMps = displaySpeed(speed, speedAcc),
            gpsAccuracyM = acc,
            lastLapS = lapRecs.lastOrNull()?.timeS ?: 0.0,
            bestLapS = best,
            laps = lapRecs.size,
            distanceM = distanceM,
            coords = coords.toList(),
        )
    }

    /** Peak linear-acceleration magnitude in g — IMU summary stat (full analysis is later scope). */
    fun onAccel(magG: Double) {
        if (magG > peakAccelG) peakAccelG = magG
    }

    /** Display-only speed gate (parity with iOS LiveSpeedGate): standstill GPS jitter reads 0.
     *  Below the ~1 m/s noise floor — or below its own reported 1σ accuracy — a GPS speed is
     *  indistinguishable from stationary. Timing/anchor logic uses the raw speed, not this. */
    private fun displaySpeed(speed: Double, accuracy: Double): Double {
        if (speed < 1.0) return 0.0
        if (accuracy > 0 && speed < accuracy) return 0.0
        return speed
    }

    /** Called ~5 Hz by the service so the running lap clock ticks smoothly. */
    fun tick() {
        if (!_state.value.isRecording) return
        val base = lapStartT ?: sessionStartT
        _state.value = _state.value.copy(lapTimeS = now() - base)
    }

    /** Finalize + persist. Returns the saved session (empty-lap runs are still saved). */
    fun finish(context: Context): Session? {
        if (!_state.value.isRecording) return null
        val s = Session(
            dateMillis = startWallMillis,
            trackName = "Free Ride",
            laps = lapRecs.toList(),
            bestLapS = lapRecs.minOfOrNull { it.timeS } ?: 0.0,
            distanceM = distanceM,
            points = points.toList(),
        )
        SessionRepo(context).save(s)
        _state.value = RecordingState()   // isRecording = false
        engine = null
        return s
    }

    fun discard() {
        _state.value = RecordingState()
        engine = null
    }
}
