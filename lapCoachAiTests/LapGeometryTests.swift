// LapGeometryTests.swift
// LapCoachAI (SP2) — RenderedLap / LapGeometryBuilder: RLE colour runs, per-sector
// segmentation, bounding region, and the interpolating replay sampler.

import Testing
import Foundation
import SwiftData
import CoreLocation
import MapKit
@testable import lapCoachAi

@Suite struct LapGeometryTests {

    // Metres → degrees at the equator (matches the SP1 synthetic-stream convention).
    private static let mPerDeg = 1.0 / 111_320.0

    // MARK: - (A) Pure: run coalescing, region, sampler (no telemetry file, no gates)

    @Test @MainActor func runsCoalesceCoverPathAndSampleInterpolates() {
        // Straight east line, 21 fixes, triangular speed 5→25→5 so several buckets appear.
        var gps: [GPSSample] = []
        let count = 21
        for i in 0..<count {
            let e = Double(i) * 20.0
            let speed = 5.0 + 20.0 * (1.0 - abs(Double(i) - 10.0) / 10.0)
            gps.append(GPSSample(t: Double(i),
                                 latitude: 0,
                                 longitude: e * Self.mPerDeg,
                                 altitude: 0,
                                 speed: speed, speedAccuracy: 1,
                                 course: 90, courseAccuracy: 1,
                                 horizontalAccuracy: 5, verticalAccuracy: 5))
        }
        let lap = LapData(lapNumber: 1, lapTime: 20, maxSpeed: 25, avgSpeed: 15,
                          startT: 0, endT: 20, isComplete: true, isOutLap: false)

        // No sector gates → whole line is sector 1; runs coalesce purely by speed bucket.
        let r = LapGeometryBuilder.build(lap: lap, gps: gps, sectorGates: nil)

        #expect(r.rawCoordinates.count == count)
        #expect(r.smoothed.count > count)                 // subdivisions inserted interior points
        #expect(!r.runs.isEmpty)
        #expect(r.runs.allSatisfy { $0.sector == 1 })     // default sector when no gates
        #expect(Set(r.runs.map { $0.bucket }).count >= 2) // colour RLE is doing work

        // Runs tile the smoothed path: head→tail, chained without gaps, no redundant splits.
        let first = try? #require(r.runs.first)
        let last = try? #require(r.runs.last)
        #expect(first?.coordinates.first?.longitude == r.smoothed.first?.longitude)
        #expect(last?.coordinates.last?.longitude == r.smoothed.last?.longitude)
        for i in 1..<r.runs.count {
            let a = r.runs[i - 1].coordinates.last!
            let b = r.runs[i].coordinates.first!
            #expect(a.latitude == b.latitude && a.longitude == b.longitude)   // shared bridge vertex
            #expect(r.runs[i - 1].bucket != r.runs[i].bucket)                 // sector uniform → bucket changed
        }

        // Region encloses every raw fix (with padding).
        for c in r.rawCoordinates {
            #expect(abs(c.latitude - r.region.center.latitude) <= r.region.span.latitudeDelta / 2 + 1e-9)
            #expect(abs(c.longitude - r.region.center.longitude) <= r.region.span.longitudeDelta / 2 + 1e-9)
        }

        // Sampler: endpoints pin to the raw ends; a midpoint interpolates on the line.
        let atStart = r.sample(atSessionTime: 0)
        #expect(abs(atStart.coordinate.longitude - gps.first!.longitude) < 1e-9)
        #expect(atStart.sector == 1)
        let atEnd = r.sample(atSessionTime: 20)
        #expect(abs(atEnd.coordinate.longitude - gps.last!.longitude) < 1e-9)
        let atMid = r.sample(atSessionTime: 10.5)
        #expect(atMid.coordinate.longitude > gps[10].longitude && atMid.coordinate.longitude < gps[11].longitude)
        #expect(abs(atMid.coordinate.latitude) < 1e-6)
        #expect(atMid.speed > 0)
    }

    // MARK: - (B) Integration: .lct round-trip → gates → RenderedLap → sector split at ⅓/⅔

    /// A single clean lap driving due north, 62 fixes at ~15 m / 1 Hz, triangular speed for
    /// colour variety. Total distance ≈ 915 m, so ⅓/⅔ splits fall between fixes (no coincident gate).
    private func northLineFixes() -> [GPSSample] {
        var out: [GPSSample] = []
        let count = 62
        for i in 0..<count {
            let n = Double(i) * 15.0
            let peak = 30.5
            let speed = 5.0 + 25.0 * (1.0 - abs(Double(i) - peak) / peak)   // 5 → ~29.6 → 5
            out.append(GPSSample(t: Double(i),
                                 latitude: n * Self.mPerDeg,
                                 longitude: 0,
                                 altitude: 0,
                                 speed: speed, speedAccuracy: 1,
                                 course: 0, courseAccuracy: 1,
                                 horizontalAccuracy: 5, verticalAccuracy: 5))
        }
        return out
    }

    @Test @MainActor func buildFromTelemetryFileSegmentsSectorsAtThirds() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LapGeomTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Write a synthetic .lct (flush, no finalize — the reader tolerates the open tail).
        let sessionId = UUID()
        let fileURL = dir.appendingPathComponent("\(sessionId.uuidString).lct")
        let header = TelemetryHeader(formatVersion: 1, sessionUUID: sessionId,
                                     anchorWallEpoch: 1_700_000_000, anchorUptime: 1_000)
        let writer = try TelemetryWriter(fileURL: fileURL, header: header)
        for f in northLineFixes() { await writer.appendGPS(f) }
        try await writer.flush()

        // Read it back; derive everything from the read-back samples so F32 quantisation cancels.
        let reader = try TelemetryReader(fileURL: fileURL)
        let gps = reader.allGPS()
        #expect(gps.count == 62)

        let firstFix = try #require(gps.first)
        let lastFix = try #require(gps.last)
        let lapStart = firstFix.t
        let lapEnd = lastFix.t
        let lap = LapData(lapNumber: 1, lapTime: lapEnd - lapStart, maxSpeed: 30, avgSpeed: 15,
                          startT: lapStart, endT: lapEnd, isComplete: true, isOutLap: false)

        let gates = try #require(SectorGating.sectorGates(referenceLap: gps))
        let rendered = LapGeometryBuilder.build(lap: lap, gps: gps, sectorGates: gates)

        // Raw coords 1:1 with the fixes.
        #expect(rendered.rawCoordinates.count == gps.count)

        // Runs cover the smoothed path end-to-end and chain without gaps.
        let firstRun = try #require(rendered.runs.first)
        let lastRun = try #require(rendered.runs.last)
        #expect(firstRun.coordinates.first!.latitude == rendered.smoothed.first!.latitude)
        #expect(lastRun.coordinates.last!.latitude == rendered.smoothed.last!.latitude)
        for i in 1..<rendered.runs.count {
            let prevEnd = rendered.runs[i - 1].coordinates.last!
            let curStart = rendered.runs[i].coordinates.first!
            #expect(prevEnd.latitude == curStart.latitude && prevEnd.longitude == curStart.longitude)
        }

        // All three sectors appear, and several speed buckets.
        #expect(Set(rendered.runs.map { $0.sector }) == [1, 2, 3])
        #expect(Set(rendered.runs.map { $0.bucket }).count >= 2)

        // Cumulative along-track distance over the read-back fixes.
        var cum = [0.0]
        for i in 1..<gps.count {
            let d = GateGeometry.distanceMeters(latA: gps[i - 1].latitude, lonA: gps[i - 1].longitude,
                                                latB: gps[i].latitude, lonB: gps[i].longitude)
            cum.append(cum[i - 1] + d)
        }
        let D = cum.last!

        // Sector transitions (by fix session-time) land near D/3 and 2D/3.
        func firstIndex(sector: Int) -> Int? {
            for i in gps.indices where rendered.sample(atSessionTime: gps[i].t).sector == sector { return i }
            return nil
        }
        let s2Start = try #require(firstIndex(sector: 2))
        let s3Start = try #require(firstIndex(sector: 3))
        #expect(abs(cum[s2Start] - D / 3) < D * 0.12)
        #expect(abs(cum[s3Start] - 2 * D / 3) < D * 0.12)

        // sample() at the lap midpoint is on the driven line and in the middle sector.
        let mid = rendered.sample(atSessionTime: (lapStart + lapEnd) / 2)
        #expect(mid.sector == 2)
        #expect(mid.speed > 0 && mid.speed <= 30)
        let nearest = gps.map {
            GateGeometry.distanceMeters(latA: mid.coordinate.latitude, lonA: mid.coordinate.longitude,
                                        latB: $0.latitude, lonB: $0.longitude)
        }.min()!
        #expect(nearest < 15)
    }
}
