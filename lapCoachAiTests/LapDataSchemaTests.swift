//
//  LapDataSchemaTests.swift
//  lapCoachAiTests
//
//  V2 additive fields on LapSession and LapData round-trip through SwiftData.
//

import Testing
import Foundation
import SwiftData
@testable import lapCoachAi

@Suite("V2 row fields")
struct LapDataSchemaTests {

    /// Fresh in-memory context over the two row models under test.
    private func makeContext() throws -> ModelContext {
        let schema = Schema([LapSession.self, LapData.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    @Test("LapSession persists and reloads its new V2 fields")
    func lapSessionNewFieldsRoundTrip() throws {
        let context = try makeContext()

        let sessionId = UUID()
        let trackId = UUID()
        let session = LapSession(
            id: sessionId,
            trackName: "Round-Trip Circuit",
            date: Date(timeIntervalSince1970: 1_000_000),
            totalLaps: 2,
            bestLapTime: 44.10,
            userId: "user-123",
            telemetryFileName: "\(sessionId).lct",
            trackId: trackId,
            anchorWallEpoch: 1_720_000_000.5,
            anchorUptime: 12_345.678,
            state: "recording",
            schemaVersion: 2,
            worstThermalState: 3
        )
        context.insert(session)
        try context.save()

        let rows = try context.fetch(FetchDescriptor<LapSession>())
        let row = try #require(rows.first)
        #expect(row.id == sessionId)
        #expect(row.telemetryFileName == "\(sessionId).lct")
        #expect(row.trackId == trackId)
        #expect(row.anchorWallEpoch == 1_720_000_000.5)
        #expect(row.anchorUptime == 12_345.678)
        #expect(row.state == "recording")
        #expect(row.schemaVersion == 2)
        #expect(row.worstThermalState == 3)
    }

    @Test("LapData persists and reloads its new V2 fields")
    func lapDataNewFieldsRoundTrip() throws {
        let context = try makeContext()

        let lapId = UUID()
        let lap = LapData(
            lapNumber: 0,
            lapTime: 61.5,
            maxSpeed: 27.0,
            avgSpeed: 19.0,
            id: lapId,
            startT: 5.25,
            endT: 66.75,
            isComplete: false,
            isOutLap: true
        )
        context.insert(lap)
        try context.save()

        let rows = try context.fetch(FetchDescriptor<LapData>())
        let row = try #require(rows.first)
        #expect(row.id == lapId)
        #expect(row.startT == 5.25)
        #expect(row.endT == 66.75)
        #expect(row.isComplete == false)
        #expect(row.isOutLap == true)
    }

    @Test("LapData applies V2 defaults for legacy call sites")
    func lapDataDefaults() throws {
        let context = try makeContext()

        // The legacy 4-argument initializer must still compile and yield safe defaults.
        let lap = LapData(lapNumber: 1, lapTime: 45.0, maxSpeed: 30.0, avgSpeed: 25.0)
        context.insert(lap)
        try context.save()

        let rows = try context.fetch(FetchDescriptor<LapData>())
        let row = try #require(rows.first)
        #expect(row.isComplete == true)
        #expect(row.isOutLap == false)
        #expect(row.startT == nil)
        #expect(row.endT == nil)
    }
}
