import Testing
import Foundation
@testable import lapCoachAi

struct TelemetryWriterTests {

    private func tempURL() -> (dir: URL, file: URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lct-writer-\(UUID().uuidString)", isDirectory: true)
        return (dir, dir.appendingPathComponent("session.lct"))
    }

    @Test func writesDecodableSessionThenFinalize() async throws {
        let (dir, url) = tempURL()
        defer { try? FileManager.default.removeItem(at: dir) }
        let header = TelemetryHeader(formatVersion: 1, sessionUUID: UUID(),
                                     anchorWallEpoch: 1_700_000_000, anchorUptime: 1000)
        let writer = try TelemetryWriter(fileURL: url, header: header)

        for i in 0..<5 {
            await writer.appendGPS(GPSSample(t: Double(i), latitude: 24.9 + Double(i) * 1e-4, longitude: 67.0,
                                             altitude: 10, speed: 20, speedAccuracy: 1, course: 90,
                                             courseAccuracy: 2, horizontalAccuracy: 5, verticalAccuracy: 6))
        }
        let motion = (0..<100).map {
            MotionSample(t: Double($0) * 0.01, userAccel: SIMD3<Float>(0.1, 0.2, 0.3),
                         rotationRate: SIMD3<Float>(0, 0, 0), attitude: SIMD4<Float>(1, 0, 0, 0))
        }
        await writer.appendMotionBatch(motion, quality: QualityRecord(t: 0, vibrationRMS: 0.1, clipCount: 0,
                                                                       backgrounded: false, thermalState: 0))
        await writer.appendEvent(TelemetryEvent(t: 2.5, kind: .lapCrossing, lapNumber: 0, flags: 0b01))
        let counts = try await writer.finalize()
        #expect(counts.gpsCount == 5)
        #expect(counts.motionCount == 100)

        let raw = try Data(contentsOf: url)
        #expect(raw.count > TelemetryFormat.headerSize)
        let decHeader = try TelemetryFormat.decodeHeader(raw)
        #expect(decHeader.sessionUUID == header.sessionUUID)

        var off = TelemetryFormat.headerSize
        var gps = 0, mot = 0, ev = 0
        while let scanned = TelemetryFormat.scanChunk(raw, at: off) {
            #expect(TelemetryFormat.verifyCRC(raw, payload: scanned.payload, expected: scanned.header.crc32))
            switch ChunkKind(rawValue: scanned.header.kind) {
            case .gps: gps += scanned.header.sampleCount
            case .motion: mot += scanned.header.sampleCount
            case .event: ev += scanned.header.sampleCount
            default: break
            }
            off = scanned.next
        }
        #expect(gps == 5)
        #expect(mot == 100)
        #expect(ev == 1)
    }

    @Test func abortDeletesFile() async throws {
        let (dir, url) = tempURL()
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = try TelemetryWriter(fileURL: url,
                                         header: TelemetryHeader(formatVersion: 1, sessionUUID: UUID(),
                                                                 anchorWallEpoch: 0, anchorUptime: 0))
        await writer.appendGPS(GPSSample(t: 0, latitude: 1, longitude: 2, altitude: 0, speed: 0,
                                         speedAccuracy: 0, course: 0, courseAccuracy: 0,
                                         horizontalAccuracy: 5, verticalAccuracy: 5))
        #expect(FileManager.default.fileExists(atPath: url.path))
        await writer.abort()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func abortAfterFinalizeDoesNotDeleteFile() async throws {
        let (dir, url) = tempURL()
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = try TelemetryWriter(fileURL: url,
                                         header: TelemetryHeader(formatVersion: 1, sessionUUID: UUID(),
                                                                 anchorWallEpoch: 0, anchorUptime: 0))
        await writer.appendGPS(GPSSample(t: 0, latitude: 1, longitude: 2, altitude: 0, speed: 0,
                                         speedAccuracy: 0, course: 0, courseAccuracy: 0,
                                         horizontalAccuracy: 5, verticalAccuracy: 5))
        _ = try await writer.finalize()
        #expect(FileManager.default.fileExists(atPath: url.path))

        // A caller's error-cleanup path calling abort() AFTER finalize() already
        // succeeded must not delete the fully-written, valid session file.
        await writer.abort()
        #expect(FileManager.default.fileExists(atPath: url.path))
    }
}
