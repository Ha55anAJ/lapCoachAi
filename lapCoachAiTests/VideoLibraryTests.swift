// VideoLibraryTests.swift
// LapCoachAI (SP5) — one clip per session, upsert + replace, URL resolution (spec §5.2).

import Testing
import Foundation
import SwiftData
@testable import lapCoachAi

@MainActor
@Suite("VideoLibrary", .serialized)
struct VideoLibraryTests {
    private func ctx() throws -> ModelContext {
        let schema = Schema([LapSession.self, LapData.self, TrackModel.self, TrackGate.self, VideoClip.self])
        let c = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        return ModelContext(c)
    }
    @Test func upsertOneClipPerSession() throws {
        let lib = VideoLibrary(context: try ctx())
        let sid = UUID()
        lib.set(sessionId: sid, relativePath: "a.mov", offsetSeconds: 1, durationSeconds: 60, source: .manualImport, aligned: false)
        lib.set(sessionId: sid, relativePath: "b.mov", offsetSeconds: 2, durationSeconds: 60, source: .manualImport, aligned: true)
        let clip = lib.clip(forSession: sid)
        #expect(clip != nil)
        #expect(clip?.relativePath == "b.mov")
        #expect(clip?.aligned == true)
        #expect(clip?.offsetSeconds == 2)
    }
    @Test func resolveURLNilForMissingFile() throws {
        let lib = VideoLibrary(context: try ctx())
        let sid = UUID()
        lib.set(sessionId: sid, relativePath: "nope.mov", offsetSeconds: 0, durationSeconds: 1, source: .manualImport, aligned: false)
        #expect(lib.resolveURL(lib.clip(forSession: sid)!) == nil)
    }
}
