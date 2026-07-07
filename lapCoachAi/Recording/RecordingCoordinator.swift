//  RecordingCoordinator.swift
//  lapCoachAi
//
//  Recording lifecycle owner: owns the ClockSync anchor, the .lct TelemetryWriter, and the
//  LapTimingEngine, and routes LocationService / MotionService callbacks into the writer, the
//  timing engine, the SessionStore, and the presentation delegate.

import Foundation
import CoreLocation
import SwiftData
import UIKit

@MainActor
protocol RecordingCoordinatorDelegate: AnyObject {
    func recordingLiveDidUpdate(lapTime: TimeInterval, speed: Double, location: CLLocation?, coordinates: [CLLocationCoordinate2D])
    func recordingDidCompleteLap(number: Int, lapTime: TimeInterval, best: TimeInterval, last: TimeInterval, total: Int)
    func recordingStateDidChange(isRecording: Bool)
    func recordingDidError(_ message: String)
    /// Lap timing became live: the start/finish gate exists and the engine is armed.
    /// Saved track → immediately at start; Free Ride → when the auto-anchor plants the gate.
    func recordingLapTimingArmed()
}

extension RecordingCoordinatorDelegate {
    func recordingLapTimingArmed() {}   // optional — existing conformers unaffected
}

@MainActor
final class RecordingCoordinator {
    enum Phase { case idle, armed, lapping, stopping }

    weak var delegate: RecordingCoordinatorDelegate?
    private(set) var phase: Phase = .idle
    private(set) var telemetryFileURL: URL?

    /// The active run's identity for the video-capture handoff: session id + monotonic anchor.
    /// Read BEFORE stop() (stop clears the run state). Nil when no run is active.
    var captureAnchor: (id: UUID, anchorUptime: Double)? {
        guard let sessionId, let clock else { return nil }
        return (sessionId, clock.anchorUptime)
    }

    private let location: LocationSampleSource
    private let motion: MotionService
    private let sessionStore: SessionStore
    private let trackStore: TrackStore
    private let now: @Sendable () -> (wall: Double, uptime: Double)

    private var clock: ClockSync?
    private var writer: TelemetryWriter?
    private var engine: LapTimingEngine?
    private var sessionId: UUID?
    private var currentTrackId: UUID?

    private var lapStartT: SessionTime = 0
    private var lastFixT: SessionTime = 0
    private var lapCoordinates: [CLLocationCoordinate2D] = []
    private var lapSpeeds: [Double] = []
    private var bestLapTime: TimeInterval = 0
    private var lastLapTime: TimeInterval = 0
    private var completedLaps: Int = 0
    private var worstThermalState: Int = 0     // 0 == .nominal
    private var lifecycleObservers: [NSObjectProtocol] = []

    // Single serial chain => ordered, drainable persistence across the writer + store actors.
    private var ioChain: Task<Void, Never> = Task {}
    private var reanchorTask: Task<Void, Never>?

    init(location: LocationSampleSource, motion: MotionService, sessionStore: SessionStore,
         trackStore: TrackStore, now: @escaping @Sendable () -> (wall: Double, uptime: Double)) {
        self.location = location
        self.motion = motion
        self.sessionStore = sessionStore
        self.trackStore = trackStore
        self.now = now
    }

    // MARK: - Public API

    func requestLocationPermission() { location.requestAuthorization() }

    func start(track: TrackModel, userId: String?) {
        guard phase == .idle else { return }

        let status = location.authorizationStatus
        if status == .denied || status == .restricted {
            delegate?.recordingDidError("Location access is off. LapCoach needs GPS to record a session — turn it on in Settings.")
            return
        }

        let id = UUID()
        let c = ClockSync.start(now: now)
        let fileName = "\(id.uuidString).lct"

        let url: URL
        do {
            url = try Self.telemetryFileURL(fileName: fileName)
            let header = TelemetryHeader(formatVersion: 1, sessionUUID: id,
                                         anchorWallEpoch: c.anchorWallEpoch, anchorUptime: c.anchorUptime)
            writer = try TelemetryWriter(fileURL: url, header: header)
        } catch {
            delegate?.recordingDidError("Failed to start telemetry: \(error.localizedDescription)")
            clearSessionRefs()
            return
        }

        clock = c
        sessionId = id
        currentTrackId = track.id
        telemetryFileURL = url

        lapStartT = 0; lastFixT = 0
        lapCoordinates = []; lapSpeeds = []
        bestLapTime = 0; lastLapTime = 0; completedLaps = 0

        if let gate = trackStore.startFinishGate(for: track.id) {
            engine = LapTimingEngine(gate: gate)
            delegate?.recordingLapTimingArmed()
        } else {
            engine = nil // needs calibration; the first clean pass arms the gate (see handleGPS)
        }

        ioChain = Task {}
        let store = sessionStore
        let anchorWall = c.anchorWallEpoch, anchorUp = c.anchorUptime
        let trackName = track.name, trackId = track.id, when = Date()
        enqueueIO {
            try? await store.beginSession(id: id, trackId: trackId, trackName: trackName, userId: userId,
                                          fileName: fileName, anchorWallEpoch: anchorWall,
                                          anchorUptime: anchorUp, date: when)
        }

        wireSources()
        location.start(clock: c)
        motion.start(clock: c)
        startReanchorLoop(clock: c)
        startLifecycleObservers()

        phase = .armed
        delegate?.recordingStateDidChange(isRecording: true)
    }

    func stop() async {
        guard phase == .armed || phase == .lapping else { return }
        let wasLapping = (phase == .lapping)
        phase = .stopping
        reanchorTask?.cancel()
        await reanchorTask?.value
        reanchorTask = nil
        stopLifecycleObservers()
        location.stop()
        motion.stop()

        let store = sessionStore
        let w = writer
        let sid = sessionId

        // Finalize any in-progress lap as an incomplete partial (never eligible for best).
        if wasLapping, let sid, lastFixT > lapStartT {
            let lapNumber = completedLaps + 1
            let startT = lapStartT, endT = lastFixT
            let lapTime = endT - startT
            let (mx, av) = speedStats()
            enqueueIO {
                try? await store.appendLap(sessionId: sid, lapNumber: lapNumber, lapTime: lapTime,
                                           startT: startT, endT: endT, isComplete: false, isOutLap: false,
                                           maxSpeed: mx, avgSpeed: av)
            }
            let event = TelemetryEvent(t: endT, kind: .lapCrossing, lapNumber: UInt16(clamping: lapNumber),
                                       flags: lapFlags(isOutLap: false, isComplete: false))
            enqueueIO { await w?.appendEvent(event) }
        }

        enqueueIO {
            try? await w?.flush()
            _ = try? await w?.finalize()
        }

        let best = bestLapTime, total = completedLaps, worst = worstThermalState
        if let sid {
            enqueueIO {
                try? await store.finalizeSession(sessionId: sid, totalLaps: total,
                                                 bestLapTime: best, worstThermalState: worst)
            }
        }

        await ioChain.value
        phase = .idle
        delegate?.recordingStateDidChange(isRecording: false)
        clearSessionRefs()
    }

    func cancel() async {
        guard phase != .idle else { return }
        phase = .stopping
        reanchorTask?.cancel()
        await reanchorTask?.value
        reanchorTask = nil
        stopLifecycleObservers()
        location.stop()
        motion.stop()

        let w = writer
        let url = telemetryFileURL
        let sid = sessionId
        enqueueIO { await w?.abort() }
        await ioChain.value
        // Discard the blob and the row so a cancelled session leaves no ghost in history.
        if let url { try? FileManager.default.removeItem(at: url) }
        if let sid { try? await sessionStore.deleteSession(id: sid) }

        phase = .idle
        delegate?.recordingStateDidChange(isRecording: false)
        clearSessionRefs()
    }

    // MARK: - Source wiring

    private func wireSources() {
        // LocationService delivers on the main run loop -> assumeIsolated keeps handling synchronous & ordered.
        location.onSample = { [weak self] sample in
            MainActor.assumeIsolated { self?.handleGPS(sample) }
        }
        location.onEvent = { [weak self] kind in
            MainActor.assumeIsolated { self?.handleLocationEvent(kind) }
        }
        location.onError = { [weak self] message in
            MainActor.assumeIsolated { self?.delegate?.recordingDidError(message) }
        }
        // MotionService delivers off-main (dedicated queue) -> hop to the main actor.
        motion.onBatch = { [weak self] samples, quality in
            Task { @MainActor in self?.handleMotion(samples, quality) }
        }
    }

    private func handleGPS(_ sample: GPSSample) {
        guard phase == .armed || phase == .lapping else { return }
        lastFixT = sample.t

        let w = writer
        enqueueIO { await w?.appendGPS(sample) }

        let coord = CLLocationCoordinate2D(latitude: sample.latitude, longitude: sample.longitude)
        lapCoordinates.append(coord)
        if sample.speed >= 0 { lapSpeeds.append(sample.speed) }

        let loc = CLLocation(coordinate: coord, altitude: sample.altitude,
                             horizontalAccuracy: sample.horizontalAccuracy,
                             verticalAccuracy: sample.verticalAccuracy,
                             course: sample.course, speed: sample.speed, timestamp: Date())
        delegate?.recordingLiveDidUpdate(lapTime: max(0, sample.t - lapStartT),
                                         speed: max(0, sample.speed), location: loc,
                                         coordinates: lapCoordinates)

        if engine == nil {
            tryCalibrate(with: sample)
            return
        }
        if let crossing = engine!.ingest(sample) {
            handleCrossing(crossing)
        }
    }

    private func handleCrossing(_ crossing: LapCrossing) {
        guard let sid = sessionId else { return }
        let store = sessionStore
        let w = writer
        let (mx, av) = speedStats()
        let endT = crossing.sessionTime
        let startT = lapStartT

        if crossing.isOutLap {
            let outTime = endT - startT
            enqueueIO {
                try? await store.appendLap(sessionId: sid, lapNumber: 0, lapTime: outTime,
                                           startT: startT, endT: endT, isComplete: true, isOutLap: true,
                                           maxSpeed: mx, avgSpeed: av)
            }
            let event = TelemetryEvent(t: endT, kind: .lapCrossing, lapNumber: 0,
                                       flags: lapFlags(isOutLap: true, isComplete: true))
            enqueueIO { await w?.appendEvent(event) }
            lapStartT = endT
            lapCoordinates = []; lapSpeeds = []
            phase = .lapping
        } else {
            let lapNumber = crossing.lapNumber
            let lapTime = endT - startT
            enqueueIO {
                try? await store.appendLap(sessionId: sid, lapNumber: lapNumber, lapTime: lapTime,
                                           startT: startT, endT: endT, isComplete: true, isOutLap: false,
                                           maxSpeed: mx, avgSpeed: av)
            }
            let event = TelemetryEvent(t: endT, kind: .lapCrossing, lapNumber: UInt16(clamping: lapNumber),
                                       flags: lapFlags(isOutLap: false, isComplete: true))
            enqueueIO { await w?.appendEvent(event) }

            lastLapTime = lapTime
            if bestLapTime == 0 || lapTime < bestLapTime { bestLapTime = lapTime }
            completedLaps += 1
            delegate?.recordingDidCompleteLap(number: lapNumber, lapTime: lapTime,
                                              best: bestLapTime, last: lastLapTime, total: completedLaps)
            lapStartT = endT
            lapCoordinates = []; lapSpeeds = []
        }
    }

    private func handleLocationEvent(_ kind: TelemetryEventKind) {
        guard let clock else { return }
        let sessionT = now().uptime - clock.anchorUptime
        let event = TelemetryEvent(t: sessionT, kind: kind, lapNumber: 0, flags: 0)
        let w = writer
        enqueueIO { await w?.appendEvent(event) }
    }

    // MARK: - App lifecycle (background/foreground events)

    private func startLifecycleObservers() {
        let nc = NotificationCenter.default
        let bg = nc.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.emitLifecycle(.background) }
        }
        let fg = nc.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.emitLifecycle(.foreground) }
        }
        lifecycleObservers = [bg, fg]
    }

    private func stopLifecycleObservers() {
        lifecycleObservers.forEach { NotificationCenter.default.removeObserver($0) }
        lifecycleObservers.removeAll()
    }

    private func emitLifecycle(_ kind: TelemetryEventKind) {
        guard let clock else { return }
        let sessionT = now().uptime - clock.anchorUptime
        let event = TelemetryEvent(t: sessionT, kind: kind, lapNumber: 0, flags: 0)
        let w = writer
        enqueueIO { await w?.appendEvent(event) }
    }

    private func handleMotion(_ samples: [MotionSample], _ quality: QualityRecord) {
        guard phase == .armed || phase == .lapping else { return }
        let w = writer
        enqueueIO { await w?.appendMotionBatch(samples, quality: quality) }
    }

    private func tryCalibrate(with sample: GPSSample) {
        guard let trackId = currentTrackId, sample.speed > 3, sample.course >= 0 else { return }
        trackStore.calibrateStartFinish(trackId: trackId, crossingLat: sample.latitude,
                                        crossingLon: sample.longitude, courseDegrees: sample.course, width: 20)
        if let gate = trackStore.startFinishGate(for: trackId) {
            engine = LapTimingEngine(gate: gate)
            delegate?.recordingLapTimingArmed()
        }
    }

    // MARK: - Helpers

    private func speedStats() -> (Double, Double) {
        let mx = lapSpeeds.max() ?? 0
        let av = lapSpeeds.isEmpty ? 0 : lapSpeeds.reduce(0, +) / Double(lapSpeeds.count)
        return (mx, av)
    }

    private func lapFlags(isOutLap: Bool, isComplete: Bool) -> UInt8 {
        (isOutLap ? 0b0000_0001 : 0) | (isComplete ? 0b0000_0010 : 0)
    }

    private func enqueueIO(_ op: @escaping @Sendable () async -> Void) {
        let prev = ioChain
        ioChain = Task { await prev.value; await op() }
    }

    private func startReanchorLoop(clock: ClockSync) {
        let n = now
        reanchorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if Task.isCancelled { break }
                guard let self, let w = self.writer else { break }
                await w.appendReanchor(clock.reanchor(now: n))
                // Surface a latched write failure (disk full) and stop cleanly (spec §11).
                do {
                    try await w.flush()
                } catch {
                    self.delegate?.recordingDidError("Recording stopped — could not write telemetry (\(error.localizedDescription)). Your laps so far are saved.")
                    Task { await self.stop() }
                    break
                }
            }
        }
    }

    private func clearSessionRefs() {
        writer = nil; engine = nil; clock = nil
        sessionId = nil; currentTrackId = nil; telemetryFileURL = nil
        lapCoordinates = []; lapSpeeds = []
        lapStartT = 0; lastFixT = 0
    }

    private static func telemetryFileURL(fileName: String) throws -> URL {
        let fm = FileManager.default
        let appSupport = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
        var dir = appSupport.appendingPathComponent("Telemetry", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? dir.setResourceValues(values)
        }
        return dir.appendingPathComponent(fileName)
    }
}
