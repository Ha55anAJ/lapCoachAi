// TrackStoreSectorGatesTests.swift
// LapCoachAI — TrackStore SP2 extension: derive, persist, and query sector gates.

import Testing
import Foundation
import CoreLocation
import SwiftData
@testable import lapCoachAi

// MARK: - Synthetic reference-lap helpers (local ENU frame → lat/lon)

private let kRefOriginLat = 25.0500
private let kRefOriginLon = 55.2416
private let kRefEarthRadius = 6_371_000.0

/// East/north metres about the origin → (lat, lon), matching the crossing engine's projection radius.
private func refCoord(e: Double, n: Double) -> (lat: Double, lon: Double) {
    let lat = kRefOriginLat + (n / kRefEarthRadius) * 180 / .pi
    let lon = kRefOriginLon + (e / (kRefEarthRadius * cos(kRefOriginLat * .pi / 180))) * 180 / .pi
    return (lat, lon)
}

private func refFix(t: Double, e: Double, n: Double, speed: Double = 20) -> GPSSample {
    let c = refCoord(e: e, n: n)
    return GPSSample(t: t, latitude: c.lat, longitude: c.lon, altitude: 0,
                     speed: speed, speedAccuracy: 1, course: 0, courseAccuracy: 1,
                     horizontalAccuracy: 5, verticalAccuracy: 5)
}

/// A ~300 m straight northbound reference lap (11 fixes, 30 m spacing) — well above SectorGating's 200 m minimum.
private func straightReferenceLap() -> [GPSSample] {
    (0...10).map { i in refFix(t: Double(i), e: 0, n: Double(i) * 30) }
}

/// A near-stationary reference lap (~2 m of total travel) — below the minimum distance, so degenerate.
private func degenerateReferenceLap() -> [GPSSample] {
    (0...5).map { i in refFix(t: Double(i), e: 0, n: Double(i) * 0.4) }
}

@MainActor
@Suite("TrackStore sector gates", .serialized)   // @MainActor TrackStore over its own mainless ModelContext;
                                                 // serialize so the tests never share a context concurrently.
struct TrackStoreSectorGatesTests {

    /// A fresh in-memory store over the full app schema (a 2-model subset container traps in SwiftData here,
    /// per TrackStoreTests); a plain ModelContext, not mainContext, matches the working pattern.
    private func makeInMemoryStore() throws -> TrackStore {
        let schema = Schema([LapSession.self, LapData.self, TrackModel.self, TrackGate.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: config)
        return TrackStore(context: ModelContext(container))
    }

    @Test("ensureSectorGates persists two kind==1 gates and sectorGates(for:) round-trips them")
    func ensurePersistsAndRoundTrips() throws {
        let store = try makeInMemoryStore()
        store.seedSampleTracksIfNeeded()
        let track = try #require(store.allTracks().first)

        // Precondition: a seeded track carries only its start/finish (kind 0) gate — no sector gates yet.
        #expect(store.sectorGates(for: track.id) == nil)

        let reference = straightReferenceLap()
        store.ensureSectorGates(trackId: track.id, from: reference)

        // Exactly two sector rows, orderIndex 1 then 2, with the calibration flag cleared.
        let persisted = try #require(store.allTracks().first(where: { $0.id == track.id }))
        let sectorRows = persisted.gates.filter { $0.kind == 1 }.sorted { $0.orderIndex < $1.orderIndex }
        #expect(sectorRows.count == 2)
        #expect(sectorRows.map(\.orderIndex) == [1, 2])
        #expect(sectorRows.allSatisfy { $0.needsCalibration == false })

        // Round-trip: sectorGates(for:) returns the persisted lines, matching the pure SectorGating output.
        let expected = try #require(SectorGating.sectorGates(referenceLap: reference))
        let got = try #require(store.sectorGates(for: track.id))
        #expect(abs(got.s1.aLat - expected.s1.aLat) < 1e-9)
        #expect(abs(got.s1.aLon - expected.s1.aLon) < 1e-9)
        #expect(abs(got.s1.bLat - expected.s1.bLat) < 1e-9)
        #expect(abs(got.s1.bLon - expected.s1.bLon) < 1e-9)
        #expect(abs(got.s1.expectedBearing - expected.s1.expectedBearing) < 1e-9)
        #expect(abs(got.s2.aLat - expected.s2.aLat) < 1e-9)
        #expect(abs(got.s2.aLon - expected.s2.aLon) < 1e-9)
        #expect(abs(got.s2.bLat - expected.s2.bLat) < 1e-9)
        #expect(abs(got.s2.bLon - expected.s2.bLon) < 1e-9)
        #expect(abs(got.s2.expectedBearing - expected.s2.expectedBearing) < 1e-9)
    }

    @Test("ensureSectorGates is idempotent — a second call adds no further gates")
    func ensureIsIdempotent() throws {
        let store = try makeInMemoryStore()
        store.seedSampleTracksIfNeeded()
        let track = try #require(store.allTracks().first)
        let reference = straightReferenceLap()

        store.ensureSectorGates(trackId: track.id, from: reference)
        store.ensureSectorGates(trackId: track.id, from: reference)   // second call must be a no-op

        let persisted = try #require(store.allTracks().first(where: { $0.id == track.id }))
        #expect(persisted.gates.filter { $0.kind == 1 }.count == 2)
    }

    @Test("a degenerate reference lap persists no sector gates")
    func degenerateReferenceCreatesNoGates() throws {
        let store = try makeInMemoryStore()
        store.seedSampleTracksIfNeeded()
        let track = try #require(store.allTracks().first)

        store.ensureSectorGates(trackId: track.id, from: degenerateReferenceLap())

        let persisted = try #require(store.allTracks().first(where: { $0.id == track.id }))
        #expect(persisted.gates.filter { $0.kind == 1 }.isEmpty)
        #expect(store.sectorGates(for: track.id) == nil)
    }
}
