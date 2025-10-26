// SessionViewModel.swift
// LapCoachAI - ObservableObject for managing lap sessions with GPS tracking and SwiftData persistence

import Foundation
import SwiftUI
import SwiftData
import Combine
import CoreLocation
import MapKit

@MainActor
final class SessionViewModel: NSObject, ObservableObject {
    // Published properties
    @Published private(set) var currentSession: LapSession?
    @Published private(set) var allSessions: [LapSession] = []
    @Published var isRecording: Bool = false
    @Published var errorMessage: String?
    
    // GPS Tracking Properties (Phase 1B)
    @Published var selectedTrack: Track?
    @Published var currentLapTime: Double = 0.0
    @Published var bestLapTime: Double = 0.0
    @Published var lastLapTime: Double = 0.0
    @Published var totalLaps: Int = 0
    @Published var lapCoordinates: [CLLocationCoordinate2D] = []
    @Published var currentSpeed: Double = 0.0
    @Published var currentLocation: CLLocation?
    
    // Computed property: Delta vs best lap for telemetry UI
    var deltaVsBest: Double {
        guard bestLapTime > 0 else { return 0 }
        return currentLapTime - bestLapTime
    }
    
    // Mock data for Phase 1A testing (backwards compatible)
    @Published var mockLapNumber: Int = 0
    @Published var mockLapTime: Double = 0
    @Published var mockCurrentSpeed: Double = 0
    
    private var modelContext: ModelContext?
    private let locationManager = CLLocationManager()
    private var lapStartTime: Date?
    private var isNearStartLine = false
    private var hasLeftStartLine = false
    private var currentLapCoordinates: [CLLocationCoordinate2D] = []
    private var currentLapSpeeds: [Double] = []
    private var lapTimer: Timer?
    
    override init() {
        super.init()
        setupLocationManager()
    }
    
    private func setupLocationManager() {
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.distanceFilter = 5.0
        locationManager.activityType = .automotiveNavigation
        locationManager.allowsBackgroundLocationUpdates = false
        locationManager.pausesLocationUpdatesAutomatically = false
    }
    
    func requestLocationPermission() {
        locationManager.requestWhenInUseAuthorization()
    }
    
    // MARK: - Setup
    
    func setModelContext(_ context: ModelContext) {
        self.modelContext = context
        fetchAllSessions()
    }
    
    // MARK: - GPS Session Management (Phase 1B)
    
    /// Start GPS-tracked session for a specific track
    func startSession(for track: Track) {
        guard !isRecording else {
            errorMessage = "A session is already in progress"
            return
        }
        
        selectedTrack = track
        
        let session = LapSession(
            trackName: track.name,
            date: Date(),
            totalLaps: 0,
            bestLapTime: 0
        )
        
        currentSession = session
        isRecording = true
        totalLaps = 0
        currentLapTime = 0.0
        bestLapTime = 0.0
        lastLapTime = 0.0
        lapCoordinates = []
        currentLapCoordinates = []
        currentLapSpeeds = []
        hasLeftStartLine = false
        isNearStartLine = false
        errorMessage = nil
        
        locationManager.startUpdatingLocation()
        startLapTimer()
        
        print("[SessionVM GPS] Started session: \(track.name)")
    }
    
    /// Stop GPS-tracked session
    func stopSession() {
        guard isRecording else { return }
        
        isRecording = false
        locationManager.stopUpdatingLocation()
        stopLapTimer()
        
        if lapStartTime != nil && !currentLapCoordinates.isEmpty {
            finalizeLap()
        }
        
        print("[SessionVM GPS] Stopped session")
    }
    
    private func startLapTimer() {
        lapTimer?.invalidate()
        lapStartTime = Date()
        
        lapTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self = self, let startTime = self.lapStartTime else { return }
            Task { @MainActor in
                self.currentLapTime = Date().timeIntervalSince(startTime)
            }
        }
    }
    
    private func stopLapTimer() {
        lapTimer?.invalidate()
        lapTimer = nil
        lapStartTime = nil
    }
    
    private func finalizeLap() {
        guard let session = currentSession, let startTime = lapStartTime else { return }
        
        let lapTime = Date().timeIntervalSince(startTime)
        
        let maxSpeed = currentLapSpeeds.max() ?? 0.0
        let avgSpeed = currentLapSpeeds.isEmpty ? 0.0 : currentLapSpeeds.reduce(0.0, +) / Double(currentLapSpeeds.count)
        
        totalLaps += 1
        
        let lap = LapData(
            lapNumber: totalLaps,
            lapTime: lapTime,
            maxSpeed: maxSpeed,
            avgSpeed: avgSpeed
        )
        
        session.lapData.append(lap)
        
        if bestLapTime == 0.0 || lapTime < bestLapTime {
            bestLapTime = lapTime
            session.bestLapTime = lapTime
        }
        
        session.totalLaps = totalLaps
        lastLapTime = lapTime
        
        print("[SessionVM GPS] Lap \(totalLaps): \(lapTime.formattedTime())")
        
        currentLapCoordinates = []
        currentLapSpeeds = []
        hasLeftStartLine = false
        startLapTimer()
    }
    
    private func checkStartLineProximity(location: CLLocation) {
        guard let track = selectedTrack else { return }
        
        let distance = location.distance(from: track.startLocation)
        let wasNearStartLine = isNearStartLine
        isNearStartLine = distance <= track.finishLineRadius
        
        if isNearStartLine && !wasNearStartLine && hasLeftStartLine {
            finalizeLap()
        } else if !isNearStartLine && wasNearStartLine {
            hasLeftStartLine = true
        }
    }
    
    // MARK: - Mock Session Management (Phase 1A - Backwards Compatible)
    
    func startNewSession(trackName: String) {
        guard !isRecording else {
            errorMessage = "A session is already in progress"
            return
        }
        
        let session = LapSession(
            trackName: trackName.isEmpty ? "Unknown Track" : trackName,
            date: Date(),
            totalLaps: 0,
            bestLapTime: 0
        )
        
        currentSession = session
        isRecording = true
        mockLapNumber = 0
        mockLapTime = 0
        mockCurrentSpeed = 0
        errorMessage = nil
        
        print("[SessionVM] Started mock session: \(trackName)")
    }
    
    func addMockLap() {
        guard let session = currentSession else { return }
        
        mockLapNumber += 1
        
        let lapTime = Double.random(in: 40...60)
        let maxSpeed = Double.random(in: 25...35)
        let avgSpeed = Double.random(in: 20...30)
        
        let lap = LapData(
            lapNumber: mockLapNumber,
            lapTime: lapTime,
            maxSpeed: maxSpeed,
            avgSpeed: avgSpeed
        )
        
        session.lapData.append(lap)
        
        if session.bestLapTime == 0 || lapTime < session.bestLapTime {
            session.bestLapTime = lapTime
        }
        
        session.totalLaps = session.lapData.count
        mockLapTime = lapTime
        
        print("[SessionVM] Mock lap \(mockLapNumber): \(lapTime.formattedTime())")
    }
    
    func saveSession() async {
        guard let session = currentSession, let context = modelContext else {
            errorMessage = "No active session to save"
            return
        }
        
        guard !session.lapData.isEmpty else {
            errorMessage = "Cannot save session with no laps"
            return
        }
        
        isRecording = false
        stopSession()
        
        do {
            context.insert(session)
            
            for lap in session.lapData {
                context.insert(lap)
            }
            
            try context.save()
            
            allSessions.insert(session, at: 0)
            currentSession = nil
            errorMessage = nil
            
            print("[SessionVM] Session saved: \(session.trackName)")
        } catch {
            errorMessage = "Failed to save: \(error.localizedDescription)"
            print("[SessionVM] Save error: \(error)")
        }
    }
    
    func cancelSession() {
        currentSession = nil
        isRecording = false
        stopSession()
        mockLapNumber = 0
        mockLapTime = 0
        mockCurrentSpeed = 0
        totalLaps = 0
        currentLapTime = 0.0
        bestLapTime = 0.0
        lastLapTime = 0.0
        lapCoordinates = []
        errorMessage = nil
        
        print("[SessionVM] Session cancelled")
    }
    
    func deleteSession(_ session: LapSession) {
        guard let context = modelContext else { return }
        
        do {
            context.delete(session)
            try context.save()
            
            if let index = allSessions.firstIndex(where: { $0.id == session.id }) {
                allSessions.remove(at: index)
            }
            
            errorMessage = nil
            print("[SessionVM] Deleted: \(session.trackName)")
        } catch {
            errorMessage = "Failed to delete: \(error.localizedDescription)"
            print("[SessionVM] Delete error: \(error)")
        }
    }
    
    func fetchAllSessions() {
        guard let context = modelContext else { return }
        
        let descriptor = FetchDescriptor<LapSession>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        
        do {
            allSessions = try context.fetch(descriptor)
            print("[SessionVM] Fetched \(allSessions.count) sessions")
        } catch {
            errorMessage = "Failed to fetch: \(error.localizedDescription)"
        }
    }
    
    func getBestOverallLapTime() -> Double? {
        let bestTimes = allSessions.compactMap { session -> Double? in
            guard session.bestLapTime > 0 else { return nil }
            return session.bestLapTime
        }
        return bestTimes.min()
    }
    
    func clearError() {
        errorMessage = nil
    }
    
    func updateMockSpeed() {
        mockCurrentSpeed = Double.random(in: 15...35)
    }
}

// MARK: - CLLocationManagerDelegate

extension SessionViewModel: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        
        Task { @MainActor in
            self.currentLocation = location
            self.currentSpeed = max(0, location.speed)
            
            guard self.isRecording else { return }
            
            self.currentLapCoordinates.append(location.coordinate)
            self.lapCoordinates.append(location.coordinate)
            
            if location.speed >= 0 {
                self.currentLapSpeeds.append(location.speed)
            }
            
            self.checkStartLineProximity(location: location)
        }
    }
    
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.errorMessage = "GPS error: \(error.localizedDescription)"
            print("[SessionVM GPS] Error: \(error)")
        }
    }
    
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            let status = manager.authorizationStatus
            print("[SessionVM GPS] Auth: \(status.rawValue)")
            
            if status == .denied || status == .restricted {
                self.errorMessage = "Location permission denied"
            }
        }
    }
}
