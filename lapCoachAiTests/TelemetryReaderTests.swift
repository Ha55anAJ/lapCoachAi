import Testing
import Foundation
@testable import lapCoachAi

struct TelemetryReaderTests {

    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("lct-reader-\(UUID().uuidString)", isDirectory: true)
    }
    private func makeHeader() -> TelemetryHeader {
        TelemetryHeader(formatVersion: 1, sessionUUID: UUID(), anchorWallEpoch: 1_700_000_000, anchorUptime: 500)
    }
    private func gps(_ t: Double) -> GPSSample {
        GPSSample(t: t, latitude: 24.9 + t * 1e-5, longitude: 67.0, altitude: 10, speed: 20,
                  speedAccuracy: 1, course: 90, courseAccuracy: 2, horizontalAccuracy: 5, verticalAccuracy: 6)
    }
    private func motionBatch(base: Double) -> [MotionSample] {
        (0..<100).map { MotionSample(t: base + Double($0) * 0.01, userAccel: SIMD3<Float>(0.1, 0, 0),
                                     rotationRate: SIMD3<Float>(0, 0, 0), attitude: SIMD4<Float>(1, 0, 0, 0)) }
    }
    private func quality(_ t: Double) -> QualityRecord {
        QualityRecord(t: t, vibrationRMS: 0.1, clipCount: 0, backgrounded: false, thermalState: 0)
    }

    @Test func readsBackCountsAndEvents() async throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("s.lct")
        let header = makeHeader()
        let writer = try TelemetryWriter(fileURL: url, header: header)
        for i in 0..<5 { await writer.appendGPS(gps(Double(i))) }
        await writer.appendMotionBatch(motionBatch(base: 0), quality: quality(0))
        await writer.appendEvent(TelemetryEvent(t: 2.5, kind: .lapCrossing, lapNumber: 1, flags: 0))
        _ = try await writer.finalize()

        let reader = try TelemetryReader(fileURL: url)
        #expect(reader.header.sessionUUID == header.sessionUUID)
        #expect(reader.allGPS().count == 5)
        #expect(reader.motionSamples(in: 0...10).count == 100)
        let events = reader.events()
        #expect(events.count == 1)
        #expect(events[0].kind == .lapCrossing)
        #expect(events[0].lapNumber == 1)
    }

    @Test func gpsTimeRangeSlicing() async throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("s.lct")
        let writer = try TelemetryWriter(fileURL: url, header: makeHeader())
        for i in 0..<10 { await writer.appendGPS(gps(Double(i))) }   // chunks of 4,4,2 by threshold
        _ = try await writer.finalize()

        let reader = try TelemetryReader(fileURL: url)
        #expect(reader.allGPS().count == 10)
        let slice = reader.gpsSamples(in: 2.5...6.5)
        #expect(slice.map { Int($0.t.rounded()) } == [3, 4, 5, 6])
    }

    @Test func motionTimeRangeSlicing() async throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("s.lct")
        let writer = try TelemetryWriter(fileURL: url, header: makeHeader())
        await writer.appendMotionBatch(motionBatch(base: 0), quality: quality(0))
        await writer.appendMotionBatch(motionBatch(base: 10), quality: quality(10))
        await writer.appendMotionBatch(motionBatch(base: 20), quality: quality(20))
        _ = try await writer.finalize()

        let reader = try TelemetryReader(fileURL: url)
        #expect(reader.motionSamples(in: 0...100).count == 300)
        let mid = reader.motionSamples(in: 9.0...11.0)
        #expect(mid.count == 100)                                   // only the base-10 batch
        #expect(mid.allSatisfy { $0.t >= 9.0 && $0.t <= 11.0 })
    }

    @Test func truncatedFinalChunkSkipped() async throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("s.lct")
        let writer = try TelemetryWriter(fileURL: url, header: makeHeader())
        for i in 0..<10 { await writer.appendGPS(gps(Double(i))) }   // chunks of 4,4,2
        _ = try await writer.finalize()

        var raw = try Data(contentsOf: url)
        raw.removeLast(10)     // tear the final 2-sample chunk
        let tornURL = dir.appendingPathComponent("torn.lct")
        try raw.write(to: tornURL)

        let reader = try TelemetryReader(fileURL: tornURL)
        #expect(reader.allGPS().count == 8)   // last chunk dropped, first two survive
    }

    @Test func crcCorruptChunkExcluded() async throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("s.lct")
        let writer = try TelemetryWriter(fileURL: url, header: makeHeader())
        for i in 0..<10 { await writer.appendGPS(gps(Double(i))) }   // chunks of 4,4,2
        _ = try await writer.finalize()

        var raw = try Data(contentsOf: url)
        raw[TelemetryFormat.headerSize + TelemetryFormat.chunkHeaderSize + 2] ^= 0xFF   // corrupt first chunk payload
        let corruptURL = dir.appendingPathComponent("corrupt.lct")
        try raw.write(to: corruptURL)

        let reader = try TelemetryReader(fileURL: corruptURL)
        #expect(reader.allGPS().count == 6)   // first 4-sample chunk fails CRC; other two survive
    }
}
