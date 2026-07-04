// TelemetryFormat.swift
// LapCoachAI — binary .lct codec (128-byte header + 20-byte chunk headers + records).
// Little-endian, append-only, per-chunk CRC32. Spec §5.2.

import Foundation
import Compression

// MARK: - Chunk taxonomy

enum ChunkKind: UInt8 { case gps = 1, motion = 2, event = 3, reanchor = 4, quality = 5 }
enum ChunkCodec: UInt8 { case raw = 0, lzfse = 1 }

enum TelemetryFormatError: Error, Equatable {
    case truncatedHeader
    case badMagic
    case unsupportedVersion(UInt16)
    case compressionFailed
}

// MARK: - Constants

enum TelemetryFormat {
    static let magic: [UInt8] = [0x4C, 0x43, 0x54, 0x31]   // "LCT1"
    static let version: UInt16 = 1
    static let headerSize = 128
    static let chunkHeaderSize = 20
    static let gpsRecordSize = 52
    static let motionRecordSize = 24
    static let eventRecordSize = 16
    static let reanchorRecordSize = 16
    static let qualityRecordSize = 16

    static func logicalRecordSize(kind: ChunkKind) -> Int {
        switch kind {
        case .gps: return gpsRecordSize
        case .motion: return motionRecordSize
        case .event: return eventRecordSize
        case .reanchor: return reanchorRecordSize
        case .quality: return qualityRecordSize
        }
    }
}

// MARK: - Little-endian append helpers

extension Data {
    mutating func putU8(_ v: UInt8)  { append(v) }
    mutating func putU16(_ v: UInt16) { var x = v.littleEndian; Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) } }
    mutating func putU32(_ v: UInt32) { var x = v.littleEndian; Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) } }
    mutating func putU64(_ v: UInt64) { var x = v.littleEndian; Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) } }
    mutating func putI16(_ v: Int16)  { putU16(UInt16(bitPattern: v)) }
    mutating func putF32(_ v: Float)  { putU32(v.bitPattern) }
    mutating func putF64(_ v: Double) { putU64(v.bitPattern) }
}

// MARK: - Little-endian reads at a logical (0-based) offset within a Data

enum LE {
    static func u8(_ d: Data, _ i: Int) -> UInt8 { d[d.startIndex + i] }
    static func u16(_ d: Data, _ i: Int) -> UInt16 {
        let b = d.startIndex + i
        return UInt16(d[b]) | (UInt16(d[b + 1]) << 8)
    }
    static func u32(_ d: Data, _ i: Int) -> UInt32 {
        let b = d.startIndex + i
        return UInt32(d[b]) | (UInt32(d[b + 1]) << 8) | (UInt32(d[b + 2]) << 16) | (UInt32(d[b + 3]) << 24)
    }
    static func u64(_ d: Data, _ i: Int) -> UInt64 {
        let b = d.startIndex + i
        var v: UInt64 = 0
        for k in 0..<8 { v |= UInt64(d[b + k]) << (8 * k) }
        return v
    }
    static func i16(_ d: Data, _ i: Int) -> Int16 { Int16(bitPattern: u16(d, i)) }
    static func f32(_ d: Data, _ i: Int) -> Float { Float(bitPattern: u32(d, i)) }
    static func f64(_ d: Data, _ i: Int) -> Double { Double(bitPattern: u64(d, i)) }
}

// MARK: - CRC32 (IEEE, poly 0xEDB88320)

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1) }
        return c
    }
    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for b in data { crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFFFFFF
    }
}

// MARK: - lzfse

extension TelemetryFormat {
    static func lzfseCompress(_ src: Data) -> Data? {
        if src.isEmpty { return Data() }
        let cap = src.count + 1024
        var dst = Data(count: cap)
        let n = dst.withUnsafeMutableBytes { dp -> Int in
            src.withUnsafeBytes { sp -> Int in
                compression_encode_buffer(dp.bindMemory(to: UInt8.self).baseAddress!, cap,
                                          sp.bindMemory(to: UInt8.self).baseAddress!, src.count,
                                          nil, COMPRESSION_LZFSE)
            }
        }
        return n == 0 ? nil : Data(dst.prefix(n))
    }
    static func lzfseDecompress(_ src: Data, expectedSize: Int) -> Data? {
        if expectedSize == 0 { return Data() }
        guard !src.isEmpty else { return nil }
        var dst = Data(count: expectedSize)
        let n = dst.withUnsafeMutableBytes { dp -> Int in
            src.withUnsafeBytes { sp -> Int in
                compression_decode_buffer(dp.bindMemory(to: UInt8.self).baseAddress!, expectedSize,
                                          sp.bindMemory(to: UInt8.self).baseAddress!, src.count,
                                          nil, COMPRESSION_LZFSE)
            }
        }
        return n == expectedSize ? dst : nil
    }
}

// MARK: - Header codec

extension TelemetryFormat {
    static func encodeHeader(_ h: TelemetryHeader) -> Data {
        var d = Data(capacity: headerSize)
        d.append(contentsOf: magic)                                   // 4
        d.putU16(h.formatVersion)                                     // 2
        d.putU16(0)                                                   // 2 flags
        Swift.withUnsafeBytes(of: h.sessionUUID.uuid) { d.append(contentsOf: $0) } // 16
        d.putF64(h.anchorWallEpoch)                                   // 8
        d.putF64(h.anchorUptime)                                      // 8
        if d.count < headerSize { d.append(contentsOf: [UInt8](repeating: 0, count: headerSize - d.count)) }
        return d
    }

    static func decodeHeader(_ data: Data) throws -> TelemetryHeader {
        guard data.count >= headerSize else { throw TelemetryFormatError.truncatedHeader }
        let s = data.startIndex
        guard Array(data[s..<(s + 4)]) == magic else { throw TelemetryFormatError.badMagic }
        let version = LE.u16(data, 4)
        guard version == self.version else { throw TelemetryFormatError.unsupportedVersion(version) }
        let uuidBytes = [UInt8](data[(s + 8)..<(s + 24)])
        let uuid = uuidBytes.withUnsafeBytes { UUID(uuid: $0.load(as: uuid_t.self)) }
        return TelemetryHeader(formatVersion: version, sessionUUID: uuid,
                               anchorWallEpoch: LE.f64(data, 24), anchorUptime: LE.f64(data, 32))
    }
}

// MARK: - Chunk assembly & scanning

extension TelemetryFormat {
    struct ChunkHeader: Equatable {
        var kind: UInt8
        var codec: UInt8
        var sampleCount: Int
        var firstT: SessionTime
        var byteLength: Int
        var crc32: UInt32
    }

    /// Builds a full chunk (20-byte header + on-disk payload). `payload` is the post-codec
    /// bytes; CRC32 is computed over exactly those bytes.
    static func buildChunkBytes(kind: UInt8, codec: UInt8, sampleCount: Int,
                                firstT: SessionTime, payload: Data) -> Data {
        var d = Data(capacity: chunkHeaderSize + payload.count)
        d.putU8(kind)
        d.putU8(codec)
        d.putU16(UInt16(sampleCount))
        d.putF64(firstT)
        d.putU32(UInt32(payload.count))
        d.putU32(CRC32.checksum(payload))
        d.append(payload)
        return d
    }

    static func buildChunk(kind: ChunkKind, codec: ChunkCodec, sampleCount: Int,
                           firstT: SessionTime, payload: Data) -> Data {
        buildChunkBytes(kind: kind.rawValue, codec: codec.rawValue,
                        sampleCount: sampleCount, firstT: firstT, payload: payload)
    }

    /// Reads the chunk header at logical `offset`. Returns the header, the payload byte range,
    /// and the offset of the next chunk — or nil when a full header+payload does not remain
    /// (a torn tail). CRC is NOT verified here.
    static func scanChunk(_ data: Data, at offset: Int) -> (header: ChunkHeader, payload: Range<Int>, next: Int)? {
        guard offset >= 0, data.count - offset >= chunkHeaderSize else { return nil }
        let byteLength = Int(LE.u32(data, offset + 12))
        let payloadStart = offset + chunkHeaderSize
        guard byteLength >= 0, data.count - payloadStart >= byteLength else { return nil }
        let header = ChunkHeader(kind: LE.u8(data, offset),
                                 codec: LE.u8(data, offset + 1),
                                 sampleCount: Int(LE.u16(data, offset + 2)),
                                 firstT: LE.f64(data, offset + 4),
                                 byteLength: byteLength,
                                 crc32: LE.u32(data, offset + 16))
        return (header, payloadStart..<(payloadStart + byteLength), payloadStart + byteLength)
    }

    static func verifyCRC(_ data: Data, payload: Range<Int>, expected: UInt32) -> Bool {
        let s = data.startIndex
        return CRC32.checksum(Data(data[(s + payload.lowerBound)..<(s + payload.upperBound)])) == expected
    }

    /// Returns the logical (decompressed) payload for a chunk, or nil on failure.
    static func logicalPayload(_ data: Data, header: ChunkHeader, payload: Range<Int>) -> Data? {
        let s = data.startIndex
        let slice = Data(data[(s + payload.lowerBound)..<(s + payload.upperBound)])
        guard let kind = ChunkKind(rawValue: header.kind) else { return slice }
        let expectedSize = header.sampleCount * logicalRecordSize(kind: kind)
        if header.codec == ChunkCodec.lzfse.rawValue {
            return lzfseDecompress(slice, expectedSize: expectedSize)
        }
        guard slice.count == expectedSize else { return nil }
        return slice
    }
}

// MARK: - GPS records

extension TelemetryFormat {
    static func encodeGPSPayload(_ samples: [GPSSample]) -> Data {
        var d = Data(capacity: samples.count * gpsRecordSize)
        for s in samples {
            d.putF64(s.t)
            d.putF64(s.latitude)
            d.putF64(s.longitude)
            d.putF32(Float(s.altitude))
            d.putF32(Float(s.speed))
            d.putF32(Float(s.speedAccuracy))
            d.putF32(Float(s.course))
            d.putF32(Float(s.courseAccuracy))
            d.putF32(Float(s.horizontalAccuracy))
            d.putF32(Float(s.verticalAccuracy))
        }
        return d
    }

    static func decodeGPSPayload(_ p: Data, count: Int) -> [GPSSample] {
        var out: [GPSSample] = []; out.reserveCapacity(count)
        var o = 0
        for _ in 0..<count {
            out.append(GPSSample(t: LE.f64(p, o),
                                 latitude: LE.f64(p, o + 8),
                                 longitude: LE.f64(p, o + 16),
                                 altitude: Double(LE.f32(p, o + 24)),
                                 speed: Double(LE.f32(p, o + 28)),
                                 speedAccuracy: Double(LE.f32(p, o + 32)),
                                 course: Double(LE.f32(p, o + 36)),
                                 courseAccuracy: Double(LE.f32(p, o + 40)),
                                 horizontalAccuracy: Double(LE.f32(p, o + 44)),
                                 verticalAccuracy: Double(LE.f32(p, o + 48))))
            o += gpsRecordSize
        }
        return out
    }

    static func gpsChunk(_ samples: [GPSSample]) -> Data {
        buildChunk(kind: .gps, codec: .raw, sampleCount: samples.count,
                   firstT: samples.first?.t ?? 0, payload: encodeGPSPayload(samples))
    }
}

// MARK: - Motion records (int16-quantized, lzfse per chunk)

extension TelemetryFormat {
    static let motionAccelScale: Float = 0.001      // g per count (1 mg)
    static let motionRateScale: Float = 0.001       // rad/s per count
    static let motionQuatScale: Float = 1.0 / 32767.0

    private static func quantize(_ v: Float, _ scale: Float) -> Int16 {
        let r = (v / scale).rounded()
        if r >= 32767 { return 32767 }
        if r <= -32768 { return -32768 }
        return Int16(r)
    }

    static func encodeMotionPayload(_ samples: [MotionSample]) -> Data {
        var d = Data(capacity: samples.count * motionRecordSize)
        for s in samples {
            d.putF32(Float(s.t))
            d.putI16(quantize(s.userAccel[0], motionAccelScale))
            d.putI16(quantize(s.userAccel[1], motionAccelScale))
            d.putI16(quantize(s.userAccel[2], motionAccelScale))
            d.putI16(quantize(s.rotationRate[0], motionRateScale))
            d.putI16(quantize(s.rotationRate[1], motionRateScale))
            d.putI16(quantize(s.rotationRate[2], motionRateScale))
            d.putI16(quantize(s.attitude[0], motionQuatScale))
            d.putI16(quantize(s.attitude[1], motionQuatScale))
            d.putI16(quantize(s.attitude[2], motionQuatScale))
            d.putI16(quantize(s.attitude[3], motionQuatScale))
        }
        return d
    }

    static func decodeMotionPayload(_ p: Data, count: Int) -> [MotionSample] {
        var out: [MotionSample] = []; out.reserveCapacity(count)
        var o = 0
        for _ in 0..<count {
            let t = Double(LE.f32(p, o))
            let acc = SIMD3<Float>(Float(LE.i16(p, o + 4)) * motionAccelScale,
                                   Float(LE.i16(p, o + 6)) * motionAccelScale,
                                   Float(LE.i16(p, o + 8)) * motionAccelScale)
            let rot = SIMD3<Float>(Float(LE.i16(p, o + 10)) * motionRateScale,
                                   Float(LE.i16(p, o + 12)) * motionRateScale,
                                   Float(LE.i16(p, o + 14)) * motionRateScale)
            let att = SIMD4<Float>(Float(LE.i16(p, o + 16)) * motionQuatScale,
                                   Float(LE.i16(p, o + 18)) * motionQuatScale,
                                   Float(LE.i16(p, o + 20)) * motionQuatScale,
                                   Float(LE.i16(p, o + 22)) * motionQuatScale)
            out.append(MotionSample(t: t, userAccel: acc, rotationRate: rot, attitude: att))
            o += motionRecordSize
        }
        return out
    }

    static func motionChunk(_ samples: [MotionSample]) -> Data {
        let raw = encodeMotionPayload(samples)
        let first = SessionTime(samples.first?.t ?? 0)
        if let comp = lzfseCompress(raw), comp.count < raw.count {
            return buildChunk(kind: .motion, codec: .lzfse, sampleCount: samples.count, firstT: first, payload: comp)
        }
        return buildChunk(kind: .motion, codec: .raw, sampleCount: samples.count, firstT: first, payload: raw)
    }
}

// MARK: - Event records

extension TelemetryFormat {
    static func encodeEventPayload(_ events: [TelemetryEvent]) -> Data {
        var d = Data(capacity: events.count * eventRecordSize)
        for e in events {
            d.putF64(e.t)               // 8
            d.putU8(e.kind.rawValue)    // 1
            d.putU8(e.flags)            // 1
            d.putU16(e.lapNumber)       // 2
            d.putU32(0)                 // 4 pad → 16
        }
        return d
    }

    static func decodeEventPayload(_ p: Data, count: Int) -> [TelemetryEvent] {
        var out: [TelemetryEvent] = []; out.reserveCapacity(count)
        var o = 0
        for _ in 0..<count {
            let t = LE.f64(p, o)
            let kind = TelemetryEventKind(rawValue: LE.u8(p, o + 8)) ?? .lapCrossing
            let flags = LE.u8(p, o + 9)
            let lap = LE.u16(p, o + 10)
            out.append(TelemetryEvent(t: t, kind: kind, lapNumber: lap, flags: flags))
            o += eventRecordSize
        }
        return out
    }

    static func eventChunk(_ events: [TelemetryEvent]) -> Data {
        buildChunk(kind: .event, codec: .raw, sampleCount: events.count,
                   firstT: events.first?.t ?? 0, payload: encodeEventPayload(events))
    }
}

// MARK: - Reanchor records

extension TelemetryFormat {
    static func encodeReanchorPayload(_ recs: [ReanchorRecord]) -> Data {
        var d = Data(capacity: recs.count * reanchorRecordSize)
        for r in recs { d.putF64(r.wallEpoch); d.putF64(r.uptime) }   // 16
        return d
    }

    static func decodeReanchorPayload(_ p: Data, count: Int) -> [ReanchorRecord] {
        var out: [ReanchorRecord] = []; out.reserveCapacity(count)
        var o = 0
        for _ in 0..<count {
            out.append(ReanchorRecord(wallEpoch: LE.f64(p, o), uptime: LE.f64(p, o + 8)))
            o += reanchorRecordSize
        }
        return out
    }

    static func reanchorChunk(_ recs: [ReanchorRecord]) -> Data {
        // Reanchor is wall/uptime, not session-time indexed; firstT is unused (0).
        buildChunk(kind: .reanchor, codec: .raw, sampleCount: recs.count,
                   firstT: 0, payload: encodeReanchorPayload(recs))
    }
}

// MARK: - Quality records

extension TelemetryFormat {
    static func encodeQualityPayload(_ recs: [QualityRecord]) -> Data {
        var d = Data(capacity: recs.count * qualityRecordSize)
        for r in recs {
            d.putF32(Float(r.t))                // 4 firstT
            d.putF32(r.vibrationRMS)            // 4
            d.putU16(r.clipCount)              // 2
            d.putU8(r.backgrounded ? 1 : 0)    // 1
            d.putU8(r.thermalState)            // 1
            d.putU32(0)                         // 4 pad → 16
        }
        return d
    }

    static func decodeQualityPayload(_ p: Data, count: Int) -> [QualityRecord] {
        var out: [QualityRecord] = []; out.reserveCapacity(count)
        var o = 0
        for _ in 0..<count {
            out.append(QualityRecord(t: Double(LE.f32(p, o)),
                                     vibrationRMS: LE.f32(p, o + 4),
                                     clipCount: LE.u16(p, o + 8),
                                     backgrounded: LE.u8(p, o + 10) != 0,
                                     thermalState: LE.u8(p, o + 11)))
            o += qualityRecordSize
        }
        return out
    }

    static func qualityChunk(_ recs: [QualityRecord]) -> Data {
        buildChunk(kind: .quality, codec: .raw, sampleCount: recs.count,
                   firstT: recs.first?.t ?? 0, payload: encodeQualityPayload(recs))
    }
}
