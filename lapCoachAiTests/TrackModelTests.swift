//
//  TrackModelTests.swift
//  lapCoachAiTests
//
//  TrackModel + TrackGate persist, relate, and cascade-delete through SwiftData.
//

import Testing
import Foundation
import SwiftData
@testable import lapCoachAi

@Suite("Track models")
struct TrackModelTests {

    /// Fresh in-memory context over the full V2 schema.
    private func makeContext() throws -> ModelContext {
        let schema = Schema([
            LapSession.self,
            LapData.self,
            TrackModel.self,
            TrackGate.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    @Test("TrackModel stores a gate and reloads the relationship")
    func trackGateRoundTrip() throws {
        let context = try makeContext()

        let track = TrackModel(
            name: "Cascade Circuit",
            legacyStartLat: 24.9261,
            legacyStartLon: 67.0928
        )
        let gate = TrackGate(
            kind: 0,
            orderIndex: 0,
            aLat: 24.9260,
            aLon: 67.0927,
            bLat: 24.9262,
            bLon: 67.0929,
            expectedBearing: 90.0,
            needsCalibration: false
        )
        gate.track = track
        track.gates = [gate]
        context.insert(track)
        context.insert(gate)
        try context.save()

        let tracks = try context.fetch(FetchDescriptor<TrackModel>())
        let savedTrack = try #require(tracks.first)
        #expect(savedTrack.name == "Cascade Circuit")
        #expect(savedTrack.legacyStartLat == 24.9261)
        #expect(savedTrack.legacyStartLon == 67.0928)
        #expect(savedTrack.gates.count == 1)

        let savedGate = try #require(savedTrack.gates.first)
        #expect(savedGate.kind == 0)
        #expect(savedGate.orderIndex == 0)
        #expect(savedGate.aLat == 24.9260)
        #expect(savedGate.bLon == 67.0929)
        #expect(savedGate.expectedBearing == 90.0)
        #expect(savedGate.needsCalibration == false)
        #expect(savedGate.track?.id == savedTrack.id)
    }

    @Test("Deleting a TrackModel cascade-deletes its gates")
    func trackCascadeDeletesGates() throws {
        let context = try makeContext()

        let track = TrackModel(name: "Cascade Circuit")
        let gateA = TrackGate(kind: 0, orderIndex: 0, expectedBearing: 90.0, needsCalibration: false)
        let gateB = TrackGate(kind: 1, orderIndex: 1, expectedBearing: 180.0, needsCalibration: true)
        gateA.track = track
        gateB.track = track
        track.gates = [gateA, gateB]
        context.insert(track)
        context.insert(gateA)
        context.insert(gateB)
        try context.save()

        #expect(try context.fetch(FetchDescriptor<TrackGate>()).count == 2)

        let savedTrack = try #require(try context.fetch(FetchDescriptor<TrackModel>()).first)
        context.delete(savedTrack)
        try context.save()

        let remainingGates = try context.fetch(FetchDescriptor<TrackGate>())
        #expect(remainingGates.isEmpty)
        #expect(try context.fetch(FetchDescriptor<TrackModel>()).isEmpty)
    }
}
