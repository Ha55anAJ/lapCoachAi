import Testing
import Foundation
@testable import lapCoachAi

struct TelemetryFormatTests {

    private func sampleHeader() -> TelemetryHeader {
        TelemetryHeader(formatVersion: 1,
                        sessionUUID: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
                        anchorWallEpoch: 1_700_000_000.25,
                        anchorUptime: 12345.5)
    }

    @Test func headerRoundTrips() throws {
        let h = sampleHeader()
        let enc = TelemetryFormat.encodeHeader(h)
        #expect(enc.count == TelemetryFormat.headerSize)
        let dec = try TelemetryFormat.decodeHeader(enc)
        #expect(dec == h)
    }

    @Test func headerRejectsBadMagic() {
        var enc = TelemetryFormat.encodeHeader(sampleHeader())
        enc[enc.startIndex] = 0x00
        #expect(throws: TelemetryFormatError.badMagic) {
            _ = try TelemetryFormat.decodeHeader(enc)
        }
    }

    @Test func headerRejectsTruncated() {
        #expect(throws: TelemetryFormatError.truncatedHeader) {
            _ = try TelemetryFormat.decodeHeader(Data([0x4C, 0x43, 0x54, 0x31]))
        }
    }

    private func sampleGPS(t: Double = 12.5, lat: Double = 24.9261, lon: Double = 67.0928) -> GPSSample {
        GPSSample(t: t, latitude: lat, longitude: lon, altitude: 15.3, speed: 22.4,
                  speedAccuracy: 1.2, course: 91.5, courseAccuracy: 3.0,
                  horizontalAccuracy: 4.5, verticalAccuracy: 6.0)
    }

    @Test func gpsChunkRoundTrips() throws {
        let g = sampleGPS()
        let chunk = TelemetryFormat.gpsChunk([g])
        let scanned = try #require(TelemetryFormat.scanChunk(chunk, at: 0))
        #expect(scanned.header.kind == ChunkKind.gps.rawValue)
        #expect(scanned.header.codec == ChunkCodec.raw.rawValue)
        #expect(scanned.header.sampleCount == 1)
        #expect(scanned.next == chunk.count)
        #expect(TelemetryFormat.verifyCRC(chunk, payload: scanned.payload, expected: scanned.header.crc32))
        let payload = try #require(TelemetryFormat.logicalPayload(chunk, header: scanned.header, payload: scanned.payload))
        let out = TelemetryFormat.decodeGPSPayload(payload, count: scanned.header.sampleCount)
        #expect(out.count == 1)
        let r = out[0]
        #expect(r.t == 12.5)
        #expect(r.latitude == 24.9261)     // Float64 → exact
        #expect(r.longitude == 67.0928)
        #expect(abs(r.altitude - 15.3) < 0.001)          // Float32 fields → tolerance
        #expect(abs(r.speed - 22.4) < 0.001)
        #expect(abs(r.horizontalAccuracy - 4.5) < 0.0005)
    }

    @Test func crcMismatchDetected() throws {
        var chunk = TelemetryFormat.gpsChunk([sampleGPS()])
        chunk[chunk.startIndex + TelemetryFormat.chunkHeaderSize] ^= 0xFF   // corrupt first payload byte
        let scanned = try #require(TelemetryFormat.scanChunk(chunk, at: 0))
        #expect(!TelemetryFormat.verifyCRC(chunk, payload: scanned.payload, expected: scanned.header.crc32))
    }

    @Test func unknownChunkSkippedByLength() throws {
        var file = TelemetryFormat.encodeHeader(sampleHeader())
        file.append(TelemetryFormat.buildChunkBytes(kind: 99, codec: 0, sampleCount: 3,
                                                    firstT: 0, payload: Data(repeating: 0xAB, count: 10)))
        file.append(TelemetryFormat.gpsChunk([sampleGPS()]))

        let first = try #require(TelemetryFormat.scanChunk(file, at: TelemetryFormat.headerSize))
        #expect(first.header.kind == 99)
        #expect(ChunkKind(rawValue: first.header.kind) == nil)   // reader ignores decode, still advances
        let second = try #require(TelemetryFormat.scanChunk(file, at: first.next))
        #expect(second.header.kind == ChunkKind.gps.rawValue)
        #expect(second.next == file.count)
        let payload = try #require(TelemetryFormat.logicalPayload(file, header: second.header, payload: second.payload))
        #expect(TelemetryFormat.decodeGPSPayload(payload, count: second.header.sampleCount)[0].latitude == 24.9261)
    }

    @Test func truncatedTailReturnsNil() throws {
        var file = TelemetryFormat.encodeHeader(sampleHeader())
        file.append(TelemetryFormat.gpsChunk([sampleGPS()]))
        file.removeLast(10)     // tear the final payload
        #expect(TelemetryFormat.scanChunk(file, at: TelemetryFormat.headerSize) == nil)

        var stub = TelemetryFormat.encodeHeader(sampleHeader())
        stub.append(Data([1, 0, 1, 0, 5]))   // < 20-byte chunk header
        #expect(TelemetryFormat.scanChunk(stub, at: TelemetryFormat.headerSize) == nil)
    }

    @Test func corruptedSampleCountReturnsNilInsteadOfCrashing() throws {
        // A valid GPS chunk of 1 sample, but with the header's sampleCount
        // fabricated to claim 6 samples over the same (unchanged) payload.
        // byteLength still matches the real payload, so scanChunk's tail
        // check passes and the CRC (which only covers payload bytes) still
        // verifies — only the cross-check against sampleCount * recordSize
        // can catch this corruption.
        let chunk = TelemetryFormat.gpsChunk([sampleGPS()])
        var scanned = try #require(TelemetryFormat.scanChunk(chunk, at: 0))
        #expect(scanned.header.sampleCount == 1)
        scanned.header.sampleCount = 6   // 6 * 52 != actual payload length (52)

        #expect(TelemetryFormat.verifyCRC(chunk, payload: scanned.payload, expected: scanned.header.crc32))
        #expect(TelemetryFormat.logicalPayload(chunk, header: scanned.header, payload: scanned.payload) == nil)
    }

    @Test func motionQuantizationRoundTripsWithLZFSE() throws {
        var samples: [MotionSample] = []
        for i in 0..<300 {
            samples.append(MotionSample(
                t: Double(i) * 0.01,
                userAccel: SIMD3<Float>(0.123, -1.045, 0.500),
                rotationRate: SIMD3<Float>(0.010, -0.250, 1.333),
                attitude: SIMD4<Float>(0.7071, 0.0, 0.7071, 0.0)))
        }
        let chunk = TelemetryFormat.motionChunk(samples)
        let scanned = try #require(TelemetryFormat.scanChunk(chunk, at: 0))
        #expect(scanned.header.kind == ChunkKind.motion.rawValue)
        #expect(scanned.header.codec == ChunkCodec.lzfse.rawValue)   // near-constant stream compresses
        #expect(scanned.header.sampleCount == 300)
        let payload = try #require(TelemetryFormat.logicalPayload(chunk, header: scanned.header, payload: scanned.payload))
        #expect(payload.count == 300 * TelemetryFormat.motionRecordSize)
        let out = TelemetryFormat.decodeMotionPayload(payload, count: scanned.header.sampleCount)
        #expect(out.count == 300)
        let s0 = out[0]
        #expect(abs(s0.userAccel.x - 0.123) < 0.001)        // 1 mg scale
        #expect(abs(s0.userAccel.y - (-1.045)) < 0.001)
        #expect(abs(s0.userAccel.z - 0.500) < 0.001)
        #expect(abs(s0.rotationRate.y - (-0.250)) < 0.001)  // 0.001 rad/s scale
        #expect(abs(s0.rotationRate.z - 1.333) < 0.001)
        #expect(abs(s0.attitude[0] - 0.7071) < 0.0001)      // 1/32767 scale
        #expect(abs(s0.attitude[2] - 0.7071) < 0.0001)
        #expect(abs(s0.t) < 0.0005)                          // t stored as Float32
        #expect(abs(out[299].t - 2.99) < 0.005)
    }

    @Test func eventReanchorQualityRoundTrip() throws {
        let e = TelemetryEvent(t: 45.25, kind: .lapCrossing, lapNumber: 3, flags: 0b10)
        let ec = TelemetryFormat.eventChunk([e])
        let es = try #require(TelemetryFormat.scanChunk(ec, at: 0))
        let ep = try #require(TelemetryFormat.logicalPayload(ec, header: es.header, payload: es.payload))
        #expect(TelemetryFormat.decodeEventPayload(ep, count: 1)[0] == e)

        let r = ReanchorRecord(wallEpoch: 1_700_000_030.0, uptime: 12375.5)
        let rc = TelemetryFormat.reanchorChunk([r])
        let rs = try #require(TelemetryFormat.scanChunk(rc, at: 0))
        let rp = try #require(TelemetryFormat.logicalPayload(rc, header: rs.header, payload: rs.payload))
        #expect(TelemetryFormat.decodeReanchorPayload(rp, count: 1)[0] == r)

        let q = QualityRecord(t: 10.0, vibrationRMS: 0.42, clipCount: 5, backgrounded: true, thermalState: 2)
        let qc = TelemetryFormat.qualityChunk([q])
        let qs = try #require(TelemetryFormat.scanChunk(qc, at: 0))
        let qp = try #require(TelemetryFormat.logicalPayload(qc, header: qs.header, payload: qs.payload))
        let q2 = TelemetryFormat.decodeQualityPayload(qp, count: 1)[0]
        #expect(q2.clipCount == 5)
        #expect(q2.backgrounded)
        #expect(q2.thermalState == 2)
        #expect(abs(q2.vibrationRMS - 0.42) < 1e-6)
        #expect(abs(q2.t - 10.0) < 0.001)
    }
}
