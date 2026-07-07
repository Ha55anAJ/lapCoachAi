// GateGeometry.kt — LapCoach Android
// Faithful port of iOS GateGeometry.swift: pure crossing geometry (equirectangular projection,
// directional segment intersection, constant-accel crossing-time interpolation, perpendicular
// gate endpoints). One mean-Earth radius unifies all projections, matching the iOS contract.
package com.mesan.lapcoach.timing

import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

/** One structurally-valid GPS fix. Speed/accuracy < 0 mean "invalid", matching the iOS convention. */
data class GpsFix(
    val t: Double,                 // session seconds, monotonic
    val latitude: Double,
    val longitude: Double,
    val speed: Double,             // m/s, < 0 if invalid
    val horizontalAccuracy: Double // m, <= 0 if invalid
)

object GateGeometry {

    /** Local tangent-plane offset in metres. x = east, y = north. */
    data class Vec2(val x: Double, val y: Double)

    /** Mean-Earth radius used by every projection in the app's crossing geometry. */
    const val EARTH_RADIUS = 6_371_000.0

    /** Equirectangular projection of a lat/lon onto the plane tangent at (midLat, midLon). */
    fun project(lat: Double, lon: Double, midLat: Double, midLon: Double, cosMidLat: Double): Vec2 {
        val dLat = (lat - midLat) * Math.PI / 180
        val dLon = (lon - midLon) * Math.PI / 180
        return Vec2(x = dLon * cosMidLat * EARTH_RADIUS, y = dLat * EARTH_RADIUS)
    }

    /** Parameter s ∈ [0,1] along P1→P2 where it crosses gate segment A–B (all projected), or null. */
    fun intersectionParameter(p1: Vec2, p2: Vec2, gateA: Vec2, gateB: Vec2): Double? {
        val rx = p2.x - p1.x
        val ry = p2.y - p1.y
        val sx = gateB.x - gateA.x
        val sy = gateB.y - gateA.y
        val denom = rx * sy - ry * sx
        if (abs(denom) <= 1e-9) return null            // parallel / zero-length
        val qpx = gateA.x - p1.x
        val qpy = gateA.y - p1.y
        val s = (qpx * sy - qpy * sx) / denom          // along the fix segment
        val u = (qpx * ry - qpy * rx) / denom          // along the gate segment
        if (s < 0 || s > 1 || u < 0 || u > 1) return null
        return s
    }

    /** Compass bearing (0° = north, clockwise) of an east/north movement vector. */
    fun bearing(east: Double, north: Double): Double {
        var deg = atan2(east, north) * 180 / Math.PI
        if (deg < 0) deg += 360
        return deg
    }

    /** Smallest absolute angular difference between two bearings, in [0, 180]. */
    fun angularDifference(a: Double, b: Double): Double {
        var d = abs(a - b) % 360
        if (d > 180) d = 360 - d
        return d
    }

    /**
     * Crossing time: linear in the intersection parameter s, refined with a constant-acceleration
     * model from v1,v2 when both speeds are valid; falls back to linear otherwise.
     */
    fun crossingTime(t1: Double, t2: Double, s: Double, v1: Double, v2: Double): Double {
        val dt = t2 - t1
        if (v1 >= 0 && v2 >= 0 && dt > 0) {
            val a = (v2 - v1) / dt
            if (abs(a) > 1e-6) {
                val dNorm = v1 * dt + 0.5 * a * dt * dt   // constant-accel arc length (normaliser)
                val disc = v1 * v1 + 2 * a * s * dNorm    // = v(at s)² ≥ 0 when v2 ≥ 0
                if (disc >= 0) {
                    val tau = (-v1 + sqrt(disc)) / a
                    if (tau in 0.0..dt) return t1 + tau
                }
            }
        }
        return t1 + s * dt
    }

    /**
     * Endpoints of a `width`-metre line centred on (centerLat, centerLon) and perpendicular to
     * `courseDegrees`. A lies at bearing course+90°, B at course−90°, each width/2 metres out.
     */
    fun gateEndpoints(
        centerLat: Double, centerLon: Double,
        courseDegrees: Double, width: Double
    ): DoubleArray {
        val halfWidth = width / 2.0
        val cosLat = cos(centerLat * Math.PI / 180.0)

        fun destination(bearingDegrees: Double): Pair<Double, Double> {
            val bearingRad = bearingDegrees * Math.PI / 180.0
            val dEast = halfWidth * sin(bearingRad)
            val dNorth = halfWidth * cos(bearingRad)
            val dLat = (dNorth / EARTH_RADIUS) * 180.0 / Math.PI
            val dLon = (dEast / (EARTH_RADIUS * cosLat)) * 180.0 / Math.PI
            return Pair(centerLat + dLat, centerLon + dLon)
        }

        val a = destination(courseDegrees + 90.0)
        val b = destination(courseDegrees - 90.0)
        return doubleArrayOf(a.first, a.second, b.first, b.second)   // aLat, aLon, bLat, bLon
    }

    /** Equirectangular ground distance in metres between two lat/lon points (about their midpoint). */
    fun distanceMeters(latA: Double, lonA: Double, latB: Double, lonB: Double): Double {
        val midLat = (latA + latB) / 2
        val cosMidLat = cos(midLat * Math.PI / 180)
        val north = (latB - latA) * Math.PI / 180 * EARTH_RADIUS
        val east = (lonB - lonA) * Math.PI / 180 * cosMidLat * EARTH_RADIUS
        return sqrt(east * east + north * north)
    }
}
