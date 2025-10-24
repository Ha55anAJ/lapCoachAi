// RecordSessionView.swift
// LapCoachAI - Placeholder screen for recording session with mock data

import SwiftUI

struct RecordSessionView: View {
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var sessionViewModel: SessionViewModel
    
    @State private var showingStartAlert = false
    @State private var showingSaveConfirmation = false
    @State private var trackName = ""
    
    var body: some View {
        ZStack {
            // Background
            LinearGradient(
                colors: [.blue.opacity(0.1), .purple.opacity(0.1)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
            
            VStack(spacing: 40) {
                Spacer()
                
                // Status Display
                if sessionViewModel.isRecording {
                    VStack(spacing: 16) {
                        Text("Recording")
                            .font(.title2)
                            .fontWeight(.bold)
                        
                        if let session = sessionViewModel.currentSession {
                            Text(session.trackName)
                                .font(.headline)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "flag.checkered.circle")
                            .font(.system(size: 60))
                            .foregroundStyle(.secondary)
                        Text("Ready to Record")
                            .font(.title2)
                            .fontWeight(.semibold)
                    }
                }
                
                // Live Stats Display
                if sessionViewModel.isRecording {
                    VStack(spacing: 20) {
                        // Current Lap Info
                        VStack(spacing: 8) {
                            Text("Lap \(sessionViewModel.mockLapNumber + 1)")
                                .font(.title3)
                                .fontWeight(.semibold)
                            
                            if sessionViewModel.mockLapTime > 0 {
                                Text("Last: \(sessionViewModel.mockLapTime.formattedTime())")
                                    .font(.headline)
                                    .foregroundStyle(Color.fastLap)
                            }
                        }
                        
                        // Stats Grid
                        HStack(spacing: 30) {
                            VStack(spacing: 4) {
                                Text("\(sessionViewModel.mockLapNumber)")
                                    .font(.title)
                                    .fontWeight(.bold)
                                Text("Laps")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            
                            VStack(spacing: 4) {
                                Text(String(format: "%.1f", sessionViewModel.mockCurrentSpeed))
                                    .font(.title)
                                    .fontWeight(.bold)
                                Text("m/s")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            
                            if let session = sessionViewModel.currentSession, session.bestLapTime > 0 {
                                VStack(spacing: 4) {
                                    Text(session.bestLapTime.formattedTime())
                                        .font(.title3)
                                        .fontWeight(.bold)
                                    Text("Best")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .padding()
                    .background(Color(.systemBackground).opacity(0.9))
                    .cornerRadius(16)
                    .shadow(radius: 5)
                }
                
                Spacer()
                
                // Control Buttons
                VStack(spacing: 16) {
                    if sessionViewModel.isRecording {
                        // Mark Lap Button
                        Button {
                            sessionViewModel.addMockLap()
                            sessionViewModel.updateMockSpeed()
                        } label: {
                            HStack {
                                Image(systemName: "flag.fill")
                                Text("Mark Lap")
                            }
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.racingOrange)
                            .foregroundStyle(.white)
                            .cornerRadius(12)
                            .shadow(radius: 5)
                        }
                        
                        HStack(spacing: 12) {
                            // Stop Button
                            Button {
                                sessionViewModel.cancelSession()
                            } label: {
                                HStack {
                                    Image(systemName: "xmark")
                                    Text("Cancel")
                                }
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(Color(.systemGray5))
                                .foregroundStyle(.primary)
                                .cornerRadius(12)
                            }
                            
                            // Save Button
                            Button {
                                showingSaveConfirmation = true
                            } label: {
                                HStack {
                                    Image(systemName: "checkmark")
                                    Text("Save")
                                }
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(Color.racingGreen)
                                .foregroundStyle(.white)
                                .cornerRadius(12)
                                .shadow(radius: 5)
                            }
                            .disabled(sessionViewModel.mockLapNumber == 0)
                        }
                    } else {
                        // Start Button
                        Button {
                            showingStartAlert = true
                        } label: {
                            HStack {
                                Image(systemName: "play.fill")
                                Text("Start Recording")
                            }
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.racingBlue)
                            .foregroundStyle(.white)
                            .cornerRadius(12)
                            .shadow(radius: 5)
                        }
                    }
                }
                .padding(.horizontal, 40)
                .padding(.bottom, 40)
            }
        }
        .navigationTitle("Record")
        .alert("Start Recording", isPresented: $showingStartAlert) {
            TextField("Track name", text: $trackName)
            Button("Cancel", role: .cancel) {
                trackName = ""
            }
            Button("Start") {
                sessionViewModel.startNewSession(trackName: trackName)
                sessionViewModel.updateMockSpeed()
                trackName = ""
            }
        } message: {
            Text("Enter a track name for this session")
        }
        .alert("Save Session?", isPresented: $showingSaveConfirmation) {
            Button("Cancel", role: .cancel) { }
            Button("Save") {
                sessionViewModel.saveSession()
            }
        } message: {
            if let session = sessionViewModel.currentSession {
                Text("Save \(session.totalLaps) laps from \(session.trackName)?")
            }
        }
        .alert("Error", isPresented: .constant(sessionViewModel.errorMessage != nil)) {
            Button("OK") {
                sessionViewModel.clearError()
            }
        } message: {
            if let error = sessionViewModel.errorMessage {
                Text(error)
            }
        }
        .onAppear {
            sessionViewModel.setModelContext(modelContext)
        }
    }
}

//#Preview {
//    NavigationStack {
//        RecordSessionView()
//    }
//    .environmentObject(SessionViewModel())
//    .modelContainer(PersistenceController.preview)
//}
