// TelemetryWriter.swift
// LapCoachAI — append-only .lct writer. Sole owner of the session's telemetry FileHandle.
// Buffers GPS between writes; motion/event/reanchor/quality are written per call. Spec §5.2.

import Foundation

actor TelemetryWriter {
    private let fileURL: URL
    private let handle: FileHandle
    private var gpsBuffer: [GPSSample] = []
    private var gpsCount = 0
    private var motionCount = 0
    private var closed = false
    private var firstWriteError: Error?

    /// GPS is ~1 Hz; flush the buffer once it holds this many so a crash loses ≤ a few seconds.
    private let gpsFlushThreshold = 4

    init(fileURL: URL, header: TelemetryHeader) throws {
        self.fileURL = fileURL
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Keep the whole Telemetry directory out of iCloud/iTunes backup (spec §5.2).
        var mutableDir = dir
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableDir.setResourceValues(values)

        FileManager.default.createFile(atPath: fileURL.path, contents: nil)
        self.handle = try FileHandle(forWritingTo: fileURL)
        try handle.write(contentsOf: TelemetryFormat.encodeHeader(header))
    }

    func appendGPS(_ s: GPSSample) {
        guard !closed else { return }
        gpsBuffer.append(s)
        if gpsBuffer.count >= gpsFlushThreshold { writeGPSChunk() }
    }

    func appendMotionBatch(_ samples: [MotionSample], quality: QualityRecord) {
        guard !closed else { return }
        writeGPSChunk()   // tie GPS flush cadence to motion batch arrival (~1-2 Hz)
        if !samples.isEmpty {
            write(TelemetryFormat.motionChunk(samples))
            motionCount += samples.count
        }
        write(TelemetryFormat.qualityChunk([quality]))
    }

    func appendEvent(_ e: TelemetryEvent) {
        guard !closed else { return }
        writeGPSChunk()   // keep events ordered after the GPS that preceded them
        write(TelemetryFormat.eventChunk([e]))
    }

    func appendReanchor(_ r: ReanchorRecord) {
        guard !closed else { return }
        write(TelemetryFormat.reanchorChunk([r]))
    }

    func flush() throws {
        guard !closed else { return }
        if let firstWriteError { throw firstWriteError }
        writeGPSChunk()
        try handle.synchronize()
    }

    func finalize() throws -> (gpsCount: Int, motionCount: Int) {
        // Already finalized (or aborted): no handle to touch. Return the counts
        // as they stood at the last successful finalize/abort — (0, 0) is only
        // reachable if nothing was ever counted, since a real finalize always
        // returns its true counts before setting `closed`.
        guard !closed else { return (gpsCount, motionCount) }
        writeGPSChunk()
        try handle.synchronize()
        try? handle.close()
        closed = true
        return (gpsCount, motionCount)
    }

    func abort() {
        guard !closed else { return }
        try? handle.close()
        closed = true
        try? FileManager.default.removeItem(at: fileURL)
    }

    // MARK: - Private

    private func writeGPSChunk() {
        guard !gpsBuffer.isEmpty else { return }
        write(TelemetryFormat.gpsChunk(gpsBuffer))
        gpsCount += gpsBuffer.count
        gpsBuffer.removeAll(keepingCapacity: true)
    }

    private func write(_ data: Data) {
        guard !closed else { return }
        do { try handle.write(contentsOf: data) }
        catch { if firstWriteError == nil { firstWriteError = error } }
    }
}
