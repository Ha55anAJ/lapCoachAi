import Testing
import Foundation
import SwiftData
@testable import lapCoachAi

@Suite("SessionStore.deleteSession")
struct SessionStoreDeleteTests {
    private func makeStore() throws -> (SessionStore, ModelContainer) {
        let schema = Schema([LapSession.self, LapData.self, TrackModel.self, TrackGate.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return (SessionStore(modelContainer: container), container)
    }

    @Test func deleteRemovesSessionAndLaps() async throws {
        let (store, container) = try makeStore()
        let id = UUID()
        try await store.beginSession(id: id, trackId: nil, trackName: "T", userId: "u",
                                     fileName: "\(id).lct", anchorWallEpoch: 1000, anchorUptime: 10, date: Date())
        try await store.appendLap(sessionId: id, lapNumber: 1, lapTime: 42, startT: 0, endT: 42,
                                  isComplete: true, isOutLap: false, maxSpeed: 30, avgSpeed: 25)
        try await store.deleteSession(id: id)

        let ctx = ModelContext(container)
        #expect(try ctx.fetch(FetchDescriptor<LapSession>()).isEmpty)
        #expect(try ctx.fetch(FetchDescriptor<LapData>()).isEmpty)   // cascade delete
    }
}
