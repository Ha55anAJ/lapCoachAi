// SessionViewModel.swift
// LapCoachAI - ObservableObject for managing lap sessions and SwiftData persistence

import Foundation
import SwiftUI
import SwiftData
import Combine

@MainActor
final class SessionViewModel: ObservableObject {
    // Published properties
    @Published private(set) var currentSession: LapSession?
    @Published private(set) var allSessions: [LapSession] = []
    @Published var isRecording: Bool = false
    @Published var errorMessage: String?
    
    // Mock data for Phase 1A testing
    @Published var mockLapNumber: Int = 0
    @Published var mockLapTime: Double = 0
    @Published var mockCurrentSpeed: Double = 0
    
    private var modelContext: ModelContext?
    
    init() {
        // Model context will be injected via environment
    }
    
    // MARK: - Setup
    
    /// Set the model context (called from environment)
    func setModelContext(_ context: ModelContext) {
        self.modelContext = context
        fetchAllSessions()
    }
    
    // MARK: - Session Management
    
    /// Start a new recording session
    /// - Parameter trackName: Name of the track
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
        
        print("[SessionVM] Started new session: \(trackName)")
    }
    
    /// Add a lap to current session (mock data for Phase 1A)
    func addMockLap() {
        guard let session = currentSession else { return }
        
        mockLapNumber += 1
        
        // Generate mock lap data
        let lapTime = Double.random(in: 40...60)
        let maxSpeed = Double.random(in: 25...35)
        let avgSpeed = Double.random(in: 20...30)
        
        let lap = LapData(
            lapNumber: mockLapNumber,
            lapTime: lapTime,
            maxSpeed: maxSpeed,
            avgSpeed: avgSpeed
        )
        
        // Add lap to session's lapData array
        session.lapData.append(lap)
        
        // Update best lap time if this lap is faster
        if session.bestLapTime == 0 || lapTime < session.bestLapTime {
            session.bestLapTime = lapTime
        }
        
        // Update total laps count
        session.totalLaps = session.lapData.count
        
        mockLapTime = lapTime
        
        print("[SessionVM] Added lap \(mockLapNumber): \(lapTime.formattedTime())")
    }
    
    /// Stop and save the current session
    func saveSession() {
        guard let session = currentSession, let context = modelContext else {
            errorMessage = "No active session to save"
            return
        }
        
        guard !session.lapData.isEmpty else {
            errorMessage = "Cannot save session with no laps"
            return
        }
        
        isRecording = false
        
        do {
            context.insert(session)
            
            // Insert all lap data
            for lap in session.lapData {
                context.insert(lap)
            }
            
            try context.save()
            
            allSessions.insert(session, at: 0)
            currentSession = nil
            errorMessage = nil
            
            print("[SessionVM] Session saved: \(session.trackName) - \(session.totalLaps) laps")
        } catch {
            errorMessage = "Failed to save session: \(error.localizedDescription)"
            print("[SessionVM] Save error: \(error)")
        }
    }
    
    /// Cancel current session without saving
    func cancelSession() {
        currentSession = nil
        isRecording = false
        mockLapNumber = 0
        mockLapTime = 0
        mockCurrentSpeed = 0
        errorMessage = nil
        
        print("[SessionVM] Session cancelled")
    }
    
    /// Delete a session
    /// - Parameter session: The session to delete
    func deleteSession(_ session: LapSession) {
        guard let context = modelContext else { return }
        
        do {
            context.delete(session)
            try context.save()
            
            if let index = allSessions.firstIndex(where: { $0.id == session.id }) {
                allSessions.remove(at: index)
            }
            
            errorMessage = nil
            print("[SessionVM] Session deleted: \(session.trackName)")
        } catch {
            errorMessage = "Failed to delete session: \(error.localizedDescription)"
            print("[SessionVM] Delete error: \(error)")
        }
    }
    
    /// Fetch all sessions from SwiftData
    func fetchAllSessions() {
        guard let context = modelContext else { return }
        
        let descriptor = FetchDescriptor<LapSession>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        
        do {
            allSessions = try context.fetch(descriptor)
            print("[SessionVM] Fetched \(allSessions.count) sessions")
        } catch {
            errorMessage = "Failed to fetch sessions: \(error.localizedDescription)"
            print("[SessionVM] Fetch error: \(error)")
        }
    }
    
    /// Get best lap time across all sessions
    func getBestOverallLapTime() -> Double? {
        let bestTimes = allSessions.compactMap { session -> Double? in
            guard session.bestLapTime > 0 else { return nil }
            return session.bestLapTime
        }
        return bestTimes.min()
    }
    
    /// Clear error message
    func clearError() {
        errorMessage = nil
    }
    
    // MARK: - Mock Data for Testing (Phase 1A)
    
    /// Simulate speed update for UI testing
    func updateMockSpeed() {
        mockCurrentSpeed = Double.random(in: 15...35)
    }
}
