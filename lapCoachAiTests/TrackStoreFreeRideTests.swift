// TrackStoreFreeRideTests.swift
// LapCoachAI — free-ride ad-hoc track creation + legacy sample-track cleanup.

import Testing
import Foundation
import SwiftData
@testable import lapCoachAi

@MainActor
@Suite("TrackStore free-ride", .serialized)
struct TrackStoreFreeRideTests {

    private func makeInMemoryStore() throws -> TrackStore {
        let schema = Schema([LapSession.self, LapData.self, TrackModel.self, TrackGate.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: config)
        return TrackStore(context: ModelContext(container))
    }

    @Test("A free-ride track has an uncalibrated start/finish gate (planted at record time)")
    func freeRideTrackIsUncalibrated() throws {
        let store = try makeInMemoryStore()
        let track = store.createFreeRideTrack()
        #expect(track.name == "Free Ride")
        #expect(store.allTracks().count == 1)
        // The gate needs calibration → not exposed yet; the coordinator plants it on the first moving fix.
        #expect(store.startFinishGate(for: track.id) == nil)
    }

    @Test("Legacy sample tracks are removed, real tracks are kept")
    func removeLegacySampleTracksKeepsRealTracks() throws {
        let store = try makeInMemoryStore()
        store.seedSampleTracksIfNeeded()                 // the 4 old hardcoded demo tracks
        let freeRide = store.createFreeRideTrack()       // a real ad-hoc track
        #expect(store.allTracks().count == 5)

        store.removeLegacySampleTracks()
        let remaining = store.allTracks()
        #expect(remaining.count == 1)
        #expect(remaining.first?.id == freeRide.id)
    }

    @Test("Cleanup is idempotent and a no-op when there are no legacy tracks")
    func removeLegacyIsIdempotent() throws {
        let store = try makeInMemoryStore()
        store.removeLegacySampleTracks()                 // nothing to remove
        #expect(store.allTracks().isEmpty)
        store.createFreeRideTrack()
        store.removeLegacySampleTracks()                 // must not touch the free-ride track
        #expect(store.allTracks().count == 1)
    }
}
