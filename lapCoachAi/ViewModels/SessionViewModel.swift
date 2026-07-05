// SessionViewModel.swift
// LapCoachAI - Presentation facade over RecordingCoordinator.
// Mirrors coordinator callbacks into the @Published surface the SwiftUI views bind to.
// Owns no CLLocationManager/Timer/geofence: recording lives in RecordingCoordinator.

import Foundation
import Combine
import SwiftUI
import SwiftData
import CoreLocation

@MainActor
final class SessionViewModel: ObservableObject, RecordingCoordinatorDelegate {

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
        await coordinator?.stop()
        fetchAllSessions()
        errorMessage = nil
        print("[SessionVM] Session finalized & saved")
    }

    func cancelSession() {
        Task {
            await coordinator?.cancel()
            resetLiveState()
            isRecording = false
            errorMessage = nil
            print("[SessionVM] Session cancelled")
        }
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
        currentSpeed = speed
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
        totalLaps = total
        bestLapTime = best
        lastLapTime = last
        print("[SessionVM] Lap \(number) complete: \(lapTime) (best \(best))")
    }

    func recordingStateDidChange(isRecording: Bool) {
        self.isRecording = isRecording
    }

    func recordingDidError(_ message: String) {
        errorMessage = message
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
