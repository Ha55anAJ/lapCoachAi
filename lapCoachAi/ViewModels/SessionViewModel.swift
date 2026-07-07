// SessionViewModel.swift
// LapCoachAI - Presentation facade over RecordingCoordinator.
// Mirrors coordinator callbacks into the @Published surface the SwiftUI views bind to.
// Owns no CLLocationManager/Timer/geofence: recording lives in RecordingCoordinator.

import Foundation
import Combine
import SwiftUI
import SwiftData
import CoreLocation
import AVFoundation

@MainActor
final class SessionViewModel: ObservableObject, RecordingCoordinatorDelegate {

    /// Single app-wide instance — shared by the SwiftUI app and the CarPlay scene so both drive
    /// the same live run. (Tests still construct their own instances via init().)
    static let shared = SessionViewModel()

    // MARK: - Published UI surface (bound by the views)

    @Published private(set) var currentSession: LapSession?
    @Published private(set) var allSessions: [LapSession] = []
    @Published var isRecording: Bool = false
    @Published var errorMessage: String?

    @Published var selectedTrack: TrackModel?
    @Published private(set) var availableTracks: [TrackModel] = []

    @Published var currentLapTime: Double = 0.0
    @Published var bestLapTime: Double = 0.0
    @Published var lastLapTime: Double = 0.0
    @Published var totalLaps: Int = 0
    @Published var lapCoordinates: [CLLocationCoordinate2D] = []
    @Published var currentSpeed: Double = 0.0
    @Published var currentLocation: CLLocation?
    @Published var totalDistance: Double = 0.0   // whole-session odometer in metres (survives lap resets)

    /// Lap timing is live (gate planted + engine armed). Free Ride: flips when the start line drops.
    @Published private(set) var lapTimingArmed: Bool = false

    /// User opted to film this run on the phone (rear camera) alongside telemetry (SP5).
    @Published var filmThisRun: Bool = false

    /// The camera is actually rolling (capture granted + started). Drives the HUD FILMING pill —
    /// REC alone means telemetry, so video state must be explicit.
    @Published private(set) var isFilming: Bool = false

    /// Voice lap coach — speaks each completed lap (time + delta vs best). Persisted preference.
    @Published var voiceCoach: Bool = UserDefaults.standard.bool(forKey: "voiceCoach") {
        didSet { UserDefaults.standard.set(voiceCoach, forKey: "voiceCoach") }
    }

    /// Delta of the running lap vs the session best (0 until a best exists).
    var deltaVsBest: Double {
        guard bestLapTime > 0 else { return 0 }
        return currentLapTime - bestLapTime
    }

    // MARK: - Recording stack (built lazily so the VM is cheap to construct/test)

    private var coordinator: RecordingCoordinator?
    private var trackStore: TrackStore?
    private var isConfigured = false
    private var lastLoc: CLLocation?   // previous live fix, for the odometer
    private var videoRecorder: SessionVideoRecorder?           // SP5 phone capture (nil unless filming)
    private var pendingCaptureTarget: (id: UUID, anchor: Double?)?

    // Smooth lap clock: GPS live updates land at ~1 Hz, far too coarse for a stopwatch. Each
    // coordinator update rebases (reported lap time, monotonic uptime); a 10 Hz display timer
    // advances the published clock between fixes so it ticks like a real timer.
    private var lapClockBase: (reported: TimeInterval, atUptime: Double)?
    private var lapClockTimer: Timer?

    init() {}

    private var mainContext: ModelContext {
        PersistenceController.shared.container.mainContext
    }

    private func ensureConfigured() {
        guard !isConfigured else { return }
        isConfigured = true

        let container = PersistenceController.shared.container
        let store = TrackStore(context: container.mainContext)
        store.removeLegacySampleTracks()   // clear old hardcoded demo tracks (Apple Park et al.)
        self.trackStore = store

        let coordinator = RecordingCoordinator(
            location: LocationService(),
            motion: MotionService(),
            sessionStore: SessionStore(modelContainer: container),
            trackStore: store,
            now: { (wall: Date().timeIntervalSince1970,
                    uptime: ProcessInfo.processInfo.systemUptime) }
        )
        coordinator.delegate = self
        self.coordinator = coordinator
    }

    // MARK: - Track catalogue

    func loadTracks() {
        ensureConfigured()
        availableTracks = trackStore?.allTracks() ?? []
    }

    /// Create + select a fresh ad-hoc track for a free ride, returning it. The recording coordinator
    /// plants the start/finish at the rider's real position on the first moving fix, so a loop yields laps.
    @discardableResult
    func beginFreeRide() -> TrackModel? {
        ensureConfigured()
        guard let track = trackStore?.createFreeRideTrack() else { return nil }
        selectedTrack = track
        return track
    }

    // MARK: - Permissions

    func requestLocationPermission() {
        ensureConfigured()
        coordinator?.requestLocationPermission()
    }

    // MARK: - Session lifecycle

    func startSession(for track: TrackModel) {
        guard !isRecording else {
            errorMessage = "A session is already in progress"
            return
        }
        ensureConfigured()
        selectedTrack = track
        resetLiveState()
        errorMessage = nil
        coordinator?.start(track: track, userId: FirebaseManager.shared.userId)
        if filmThisRun { startPhoneCapture() }
        print("[SessionVM] Start requested for \(track.name)")
    }

    func stopSession() {
        Task {
            await coordinator?.stop()
            fetchAllSessions()
            print("[SessionVM] Stop finalized")
        }
    }

    func saveSession() async {
        // Stop finalizes the partial lap, flushes the writer, and persists the
        // session row via SessionStore. Empty-lap sessions are still saved (spec §11).
        // Capture identity comes from the coordinator (the VM's currentSession is not
        // populated during a live run) and must be read BEFORE stop() clears it.
        let target = coordinator?.captureAnchor.map { (id: $0.id, anchor: Optional($0.anchorUptime)) }
        await coordinator?.stop()
        fetchAllSessions()
        finishPhoneCapture(register: target)
        errorMessage = nil
        print("[SessionVM] Session finalized & saved")
    }

    func cancelSession() {
        Task {
            await coordinator?.cancel()
            discardPhoneCapture()
            resetLiveState()
            isRecording = false
            errorMessage = nil
            print("[SessionVM] Session cancelled")
        }
    }

    // MARK: - Phone capture (SP5, optional — only when `filmThisRun`)

    /// Begin isolated rear-camera capture. Camera faults never touch the telemetry run.
    private func startPhoneCapture() {
        let rec = SessionVideoRecorder()
        rec.onFinish = { [weak self] name, up in self?.registerPhoneClip(relativePath: name, startUptime: up) }
        videoRecorder = rec
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            Task { @MainActor in
                if granted {
                    rec.start()
                    self?.isFilming = true
                } else {
                    self?.videoRecorder = nil
                    self?.errorMessage = "Camera declined — recording continues without video."
                }
            }
        }
    }

    /// Stop capture on save; the recorder's async onFinish registers the clip against `target`.
    private func finishPhoneCapture(register target: (id: UUID, anchor: Double?)?) {
        guard let rec = videoRecorder else { return }
        pendingCaptureTarget = target
        isFilming = false
        rec.stop()
    }

    private func registerPhoneClip(relativePath: String, startUptime: Double) {
        let fileURL = VideoLibrary.videosDir().appendingPathComponent(relativePath)
        guard let target = pendingCaptureTarget, let anchor = target.anchor else {
            try? FileManager.default.removeItem(at: fileURL)   // no anchor → unsyncable; drop it
            pendingCaptureTarget = nil; videoRecorder = nil; return
        }
        pendingCaptureTarget = nil
        videoRecorder = nil
        // videoTime = 0 at the frame that was captured at firstFrameSessionTime.
        let offset = VideoSync.offsetFromCapture(firstFrameSessionTime: startUptime - anchor)
        let ctx = mainContext
        Task { @MainActor in
            let duration = (try? await AVURLAsset(url: fileURL).load(.duration).seconds) ?? 0
            VideoLibrary(context: ctx).set(sessionId: target.id, relativePath: relativePath,
                                           offsetSeconds: offset, durationSeconds: duration,
                                           source: .phone, aligned: false)
        }
    }

    /// Stop + delete the orphan clip when a run is discarded.
    private func discardPhoneCapture() {
        guard let rec = videoRecorder else { return }
        isFilming = false
        rec.onFinish = { [weak self] name, _ in
            try? FileManager.default.removeItem(at: VideoLibrary.videosDir().appendingPathComponent(name))
            self?.videoRecorder = nil
        }
        rec.stop()
    }

    // MARK: - Query API

    func fetchAllSessions() {
        let uid = FirebaseManager.shared.userId
        var descriptor = FetchDescriptor<LapSession>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        if uid != nil {
            descriptor.predicate = #Predicate<LapSession> { $0.userId == uid }
        }
        do {
            allSessions = try mainContext.fetch(descriptor)
            print("[SessionVM] Fetched \(allSessions.count) sessions for user \(uid ?? "guest")")
        } catch {
            errorMessage = "Failed to fetch: \(error.localizedDescription)"
        }
    }

    func getBestOverallLapTime() -> Double? {
        allSessions.compactMap { $0.bestLapTime > 0 ? $0.bestLapTime : nil }.min()
    }

    func deleteSession(_ session: LapSession) {
        let context = mainContext
        context.delete(session)
        do {
            try context.save()
            allSessions.removeAll { $0.id == session.id }
            errorMessage = nil
            print("[SessionVM] Deleted: \(session.trackName)")
        } catch {
            errorMessage = "Failed to delete: \(error.localizedDescription)"
        }
    }

    func clearError() {
        errorMessage = nil
    }

    // MARK: - Helpers

    private func resetLiveState() {
        currentSession = nil
        lapTimingArmed = false
        isFilming = false
        currentLapTime = 0.0
        bestLapTime = 0.0
        lastLapTime = 0.0
        totalLaps = 0
        lapCoordinates = []
        currentSpeed = 0.0
        currentLocation = nil
        totalDistance = 0.0
        lastLoc = nil
    }
}

// MARK: - RecordingCoordinatorDelegate (mirror coordinator → published state)

extension SessionViewModel {
    func recordingLiveDidUpdate(lapTime: TimeInterval,
                                speed: Double,
                                location: CLLocation?,
                                coordinates: [CLLocationCoordinate2D]) {
        currentLapTime = lapTime
        lapClockBase = (lapTime, ProcessInfo.processInfo.systemUptime)   // rebase the smooth clock
        // Display gate: standstill GPS jitter must read 0, not "5 km/h while parked".
        currentSpeed = LiveSpeedGate.displaySpeed(speed, accuracy: location?.speedAccuracy ?? -1)
        currentLocation = location
        lapCoordinates = coordinates
        // Accumulate a whole-session odometer from the live fix stream (independent of lap resets).
        if let new = location {
            if let last = lastLoc { totalDistance += last.distance(from: new) }
            lastLoc = new
        }
    }

    func recordingDidCompleteLap(number: Int,
                                 lapTime: TimeInterval,
                                 best: TimeInterval,
                                 last: TimeInterval,
                                 total: Int) {
        // Voice coach speaks against the best BEFORE this lap (bestLapTime not yet updated here).
        if voiceCoach {
            LapAnnouncer.shared.announceLap(number: number, lapTime: lapTime, previousBest: bestLapTime)
        }
        totalLaps = total
        bestLapTime = best
        lastLapTime = last
        // New lap starts at the crossing: restart the smooth clock from zero now rather than
        // waiting up to a second for the next GPS-driven rebase.
        currentLapTime = 0
        lapClockBase = (0, ProcessInfo.processInfo.systemUptime)
        print("[SessionVM] Lap \(number) complete: \(lapTime) (best \(best))")
    }

    func recordingStateDidChange(isRecording: Bool) {
        self.isRecording = isRecording
        if isRecording {
            startLapClock()
        } else {
            stopLapClock()
        }
    }

    func recordingLapTimingArmed() {
        lapTimingArmed = true
    }

    func recordingDidError(_ message: String) {
        errorMessage = message
    }

    // MARK: - Smooth lap clock (10 Hz display timer between GPS fixes)

    private func startLapClock() {
        stopLapClock()
        lapClockBase = (currentLapTime, ProcessInfo.processInfo.systemUptime)
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickLapClock() }
        }
        timer.tolerance = 0.02
        RunLoop.main.add(timer, forMode: .common)
        lapClockTimer = timer
    }

    private func stopLapClock() {
        lapClockTimer?.invalidate()
        lapClockTimer = nil
        lapClockBase = nil
    }

    private func tickLapClock() {
        guard let base = lapClockBase else { return }
        currentLapTime = base.reported + (ProcessInfo.processInfo.systemUptime - base.atUptime)
    }
}

// MARK: - TrackModel display helpers (UI convenience over the seeded legacy point)

extension TrackModel {
    /// Map-center coordinate derived from the seeded legacy start point (0,0 if unseeded).
    var displayCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: legacyStartLat ?? 0, longitude: legacyStartLon ?? 0)
    }

    /// Legacy start point as a CLLocation, or nil if the track has no seeded point.
    var displayLocation: CLLocation? {
        guard let lat = legacyStartLat, let lon = legacyStartLon else { return nil }
        return CLLocation(latitude: lat, longitude: lon)
    }
}
