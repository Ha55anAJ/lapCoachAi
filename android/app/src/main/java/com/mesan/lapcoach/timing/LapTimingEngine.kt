// LapTimingEngine.kt — LapCoach Android
// Faithful port of iOS LapTimingEngine.swift: pure line-crossing lap detection over a
// (fix stream, gate). Stateful acceptance policy (accuracy gate with degraded latch, speed,
// direction, debounce); crossing math lives in GateGeometry. Crossing 0 closes the out-lap.
package com.mesan.lapcoach.timing

import kotlin.math.cos
import kotlin.math.sqrt

data class GateLine(
    val aLat: Double,
    val aLon: Double,
    val bLat: Double,
    val bLon: Double,
    val expectedBearing: Double   // degrees, 0..<360
)

data class LapCrossing(
    val sessionTime: Double,
    val lapNumber: Int,           // 0 == out-lap boundary → lap 1 start
    val isOutLap: Boolean
)

class LapTimingEngine(
    private val gate: GateLine,
    private val minLapTime: Double = 10.0,
    private val minLapDistance: Double = 100.0,
    private val accuracyThreshold: Double = 15.0,
    private val degradedAfter: Double = 180.0,
    private val degradedThreshold: Double = 20.0
) {
    // Acceptance constants (iOS spec §6.1)
    private val minCrossingSpeed = 3.0     // m/s
    private val maxBearingDelta = 60.0     // degrees

    // Projected gate (ENU metres about the gate midpoint)
    private val midLat = (gate.aLat + gate.bLat) / 2
    private val midLon = (gate.aLon + gate.bLon) / 2
    private val cosMidLat = cos(midLat * Math.PI / 180)
    private val gateA = GateGeometry.project(gate.aLat, gate.aLon, midLat, midLon, cosMidLat)
    private val gateB = GateGeometry.project(gate.bLat, gate.bLon, midLat, midLon, cosMidLat)

    // Mutable state
    private var prevFix: GpsFix? = null
    private var firstFixT: Double? = null
    private var lastCrossingT: Double? = null
    private var distanceSinceCrossing = 0.0
    private var crossingCount = 0
    private var degradedEngaged = false

    val isArmed: Boolean get() = crossingCount == 0
    val currentLapNumber: Int get() = crossingCount
    val isDegraded: Boolean get() = degradedEngaged

    /** Feed each structurally-valid fix in time order. Returns a crossing when one is accepted. */
    fun ingest(fix: GpsFix): LapCrossing? {
        if (firstFixT == null) firstFixT = fix.t

        // Degraded latch: once degradedAfter seconds pass with no crossing since the reference
        // (last crossing, or the first fix), widen the accuracy gate and stay widened.
        val reference = lastCrossingT ?: firstFixT ?: fix.t
        if (!degradedEngaged && fix.t - reference >= degradedAfter) degradedEngaged = true
        val threshold = if (degradedEngaged) degradedThreshold else accuracyThreshold

        val prev = prevFix ?: run { prevFix = fix; return null }
        val dt = fix.t - prev.t
        if (dt <= 0) return null   // out-of-order / duplicate timestamp: ignore, keep prev

        val p1 = GateGeometry.project(prev.latitude, prev.longitude, midLat, midLon, cosMidLat)
        val p2 = GateGeometry.project(fix.latitude, fix.longitude, midLat, midLon, cosMidLat)
        val segDx = p2.x - p1.x
        val segDy = p2.y - p1.y
        val segLen = sqrt(segDx * segDx + segDy * segDy)

        var result: LapCrossing? = null
        val s = GateGeometry.intersectionParameter(p1, p2, gateA, gateB)
        if (s == null) {
            distanceSinceCrossing += segLen
        } else {
            // Acceptance gates: accuracy (possibly widened), speed, direction, debounce.
            val accOK = prev.horizontalAccuracy > 0 && prev.horizontalAccuracy <= threshold &&
                fix.horizontalAccuracy > 0 && fix.horizontalAccuracy <= threshold
            val speedOK = (segLen / dt) > minCrossingSpeed
            val moveBearing = GateGeometry.bearing(east = segDx, north = segDy)
            val dirOK = GateGeometry.angularDifference(moveBearing, gate.expectedBearing) <= maxBearingDelta

            val tCross = GateGeometry.crossingTime(prev.t, fix.t, s, prev.speed, fix.speed)

            val distToCrossing = distanceSinceCrossing + s * segLen
            val last = lastCrossingT
            val debounceOK = if (last != null) {
                (tCross - last) >= minLapTime && distToCrossing >= minLapDistance
            } else {
                true   // the out-lap boundary is never debounced
            }

            if (accOK && speedOK && dirOK && debounceOK) {
                val closingLap = crossingCount          // 0 closes the out-lap, then 1..N close laps
                val isOut = crossingCount == 0
                crossingCount += 1
                lastCrossingT = tCross
                distanceSinceCrossing = (1 - s) * segLen   // carry the post-crossing remainder
                result = LapCrossing(sessionTime = tCross, lapNumber = closingLap, isOutLap = isOut)
            } else {
                distanceSinceCrossing += segLen
            }
        }
        prevFix = fix
        return result
    }
}
