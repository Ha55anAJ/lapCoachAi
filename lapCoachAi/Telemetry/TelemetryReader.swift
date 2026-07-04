// TelemetryReader.swift
// LapCoachAI — reads a finalized (or torn) .lct file. Builds a chunk index once, then
// answers time-ranged queries. CRC-failed and torn-tail chunks are excluded, never fatal.
// Spec §5.2 / §15.

import Foundation

final class TelemetryReader {

    let header: TelemetryHeader

    private let data: Data
    private let index: [IndexedChunk]

    private struct IndexedChunk {
        let header: TelemetryFormat.ChunkHeader
        let payload: Range<Int>
        let crcOK: Bool
    }

    init(fileURL: URL) throws {
        let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        self.data = data
        self.header = try TelemetryFormat.decodeHeader(data)

        var idx: [IndexedChunk] = []
        var off = TelemetryFormat.headerSize
        while let scanned = TelemetryFormat.scanChunk(data, at: off) {
            let ok = TelemetryFormat.verifyCRC(data, payload: scanned.payload, expected: scanned.header.crc32)
            idx.append(IndexedChunk(header: scanned.header, payload: scanned.payload, crcOK: ok))
            off = scanned.next
        }
        self.index = idx
    }

    // MARK: - Whole-stream reads

    func allGPS() -> [GPSSample] {
        var out: [GPSSample] = []
        for c in index where c.crcOK && c.header.kind == ChunkKind.gps.rawValue {
            guard let p = TelemetryFormat.logicalPayload(data, header: c.header, payload: c.payload) else { continue }
            out.append(contentsOf: TelemetryFormat.decodeGPSPayload(p, count: c.header.sampleCount))
        }
        return out
    }

    func events() -> [TelemetryEvent] {
        var out: [TelemetryEvent] = []
        for c in index where c.crcOK && c.header.kind == ChunkKind.event.rawValue {
            guard let p = TelemetryFormat.logicalPayload(data, header: c.header, payload: c.payload) else { continue }
            out.append(contentsOf: TelemetryFormat.decodeEventPayload(p, count: c.header.sampleCount))
        }
        return out
    }

    // MARK: - Time-ranged reads

    func gpsSamples(in range: ClosedRange<SessionTime>) -> [GPSSample] {
        sliced(kind: .gps, range: range, decode: TelemetryFormat.decodeGPSPayload) { $0.t }
    }

    func motionSamples(in range: ClosedRange<SessionTime>) -> [MotionSample] {
        sliced(kind: .motion, range: range, decode: TelemetryFormat.decodeMotionPayload) { $0.t }
    }

    // MARK: - Private

    /// Chunks are appended in time order, so `firstT` is ascending. A chunk covers
    /// [firstT, nextChunkFirstT); decode only those whose span intersects `range`.
    private func sliced<T>(kind: ChunkKind,
                           range: ClosedRange<SessionTime>,
                           decode: (Data, Int) -> [T],
                           time: (T) -> SessionTime) -> [T] {
        let refs = index.filter { $0.crcOK && $0.header.kind == kind.rawValue }
        var out: [T] = []
        for i in refs.indices {
            let ref = refs[i]
            let nextFirst = (i + 1 < refs.count) ? refs[i + 1].header.firstT : SessionTime.greatestFiniteMagnitude
            if ref.header.firstT > range.upperBound { break }
            if nextFirst < range.lowerBound { continue }
            guard let p = TelemetryFormat.logicalPayload(data, header: ref.header, payload: ref.payload) else { continue }
            for rec in decode(p, ref.header.sampleCount) where range.contains(time(rec)) { out.append(rec) }
        }
        return out
    }
}
