// LiveRecordingView.swift
// LapCoachAI - Live telemetry display during GPS recording
// Implements US-2.3 and US-2.4: Real-time performance stats

import SwiftUI
import MapKit

struct LiveRecordingView: View {
    @EnvironmentObject private var sessionViewModel: SessionViewModel
    @State private var showSaveConfirmation = false
    @State private var showCancelConfirmation = false
    
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            
            VStack(spacing: 0) {
                // Recording indicator
                recordingIndicator
                
                // Main telemetry display
                ScrollView {
                    VStack(spacing: 24) {
                        // Current Lap Time (Large Display)
                        currentLapTimeCard
                        
                        // Live Stats Grid
                        liveStatsGrid
                        
                        // Mini Map with GPS Trace
                        if !sessionViewModel.lapCoordinates.isEmpty {
                            miniMapView
                        }
                        
                        // Session Summary
                        sessionSummaryCard
                    }
                    .padding()
                }
                
                // Control Buttons (US-2.2: Stop Recording)
                controlButtons
            }
        }
        .alert("Save Session?", isPresented: $showSaveConfirmation) {
            Button("Cancel", role: .cancel) { }
            Button("Discard", role: .destructive) {
                sessionViewModel.cancelSession()
            }
            Button("Save") {
                Task {
                    await sessionViewModel.saveSession()
                }
            }
        } message: {
            Text("You have recorded \(sessionViewModel.totalLaps) lap(s). Do you want to save this session?")
        }
        .alert("Cancel Session?", isPresented: $showCancelConfirmation) {
            Button("Continue Recording", role: .cancel) { }
            Button("Discard Session", role: .destructive) {
                sessionViewModel.cancelSession()
            }
        } message: {
            Text("Are you sure? All lap data will be lost.")
        }
    }
    
    // MARK: - Recording Indicator
    
    private var recordingIndicator: some View {
        HStack {
            HStack(spacing: 8) {
                Circle()
                    .fill(.red)
                    .frame(width: 12, height: 12)
                    .overlay(
                        Circle()
                            .fill(.red)
                            .frame(width: 12, height: 12)
                            .opacity(0.3)
                            .scaleEffect(1.5)
                            .animation(.easeInOut(duration: 1).repeatForever(autoreverses: true), value: sessionViewModel.isRecording)
                    )
                
                Text("RECORDING")
                    .font(.caption.bold())
                    .foregroundStyle(.red)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.red.opacity(0.2))
            .cornerRadius(20)
            
            Spacer()
            
            if let track = sessionViewModel.selectedTrack {
                Text(track.name)
                    .font(.caption)
                    .foregroundStyle(.gray)
            }
        }
        .padding()
        .background(Color.black.opacity(0.9))
    }
    
    // MARK: - Current Lap Time (US-2.4)
    
    private var currentLapTimeCard: some View {
        VStack(spacing: 8) {
            Text("CURRENT LAP")
                .font(.caption)
                .foregroundStyle(.gray)
            
            // Large lap time display
            Text(sessionViewModel.currentLapTime.formattedTime())
                .font(.system(size: 60, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
            
            // Delta vs best lap
            if sessionViewModel.bestLapTime > 0 {
                HStack(spacing: 4) {
                    Image(systemName: sessionViewModel.deltaVsBest < 0 ? "arrow.down" : "arrow.up")
                        .font(.caption)
                    Text(String(format: "%+.2f", sessionViewModel.deltaVsBest))
                        .font(.title3.bold())
                }
                .foregroundStyle(sessionViewModel.deltaVsBest < 0 ? .green : .red)
            }
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(
            LinearGradient(
                colors: [Color.blue.opacity(0.3), Color.purple.opacity(0.2)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .cornerRadius(16)
    }
    
    // MARK: - Live Stats Grid (US-2.4)
    
    private var liveStatsGrid: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                // Current Speed
                StatCard(
                    title: "SPEED",
                    value: String(format: "%.1f", sessionViewModel.currentSpeed * 3.6),
                    icon: "speedometer",
                    color: .cyan
                )
                
                // Total Laps
                StatCard(
                    title: "LAPS",
                    value: "\(sessionViewModel.totalLaps)",
                    icon: "flag.checkered",
                    color: .orange
                )
            }
            
            HStack(spacing: 12) {
                // Best Lap Time
                StatCard(
                    title: "BEST LAP",
                    value: sessionViewModel.bestLapTime > 0 ? sessionViewModel.bestLapTime.formattedTime() : "--:--",
                    icon: "trophy.fill",
                    color: .green
                )
                
                // Last Lap Time
                StatCard(
                    title: "LAST LAP",
                    value: sessionViewModel.lastLapTime > 0 ? sessionViewModel.lastLapTime.formattedTime() : "--:--",
                    icon: "timer",
                    color: .yellow
                )
            }
        }
    }
    
    // MARK: - Mini Map View
    
    private var miniMapView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("GPS TRACE")
                .font(.caption.bold())
                .foregroundStyle(.gray)
            
            Map(position: .constant(.region(makeMapRegion()))) {
                // Start/Finish Line
                if let track = sessionViewModel.selectedTrack {
                    Annotation("START", coordinate: track.startCoordinate) {
                        Circle()
                            .fill(.green)
                            .frame(width: 12, height: 12)
                            .overlay(
                                Circle()
                                    .stroke(.white, lineWidth: 2)
                            )
                    }
                }
                
                // Current Location
                if let location = sessionViewModel.currentLocation {
                    Annotation("YOU", coordinate: location.coordinate) {
                        Circle()
                            .fill(.red)
                            .frame(width: 12, height: 12)
                            .overlay(
                                Circle()
                                    .stroke(.white, lineWidth: 2)
                            )
                    }
                }
                
                // GPS Trace Polyline
                MapPolyline(coordinates: sessionViewModel.lapCoordinates)
                    .stroke(.cyan, lineWidth: 3)
            }
            .frame(height: 200)
            .cornerRadius(12)
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(.cyan.opacity(0.5), lineWidth: 2)
            )
        }
    }
    
    // MARK: - Session Summary Card
    
    private var sessionSummaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("SESSION SUMMARY")
                .font(.caption.bold())
                .foregroundStyle(.gray)
            
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Total Laps")
                        .font(.caption)
                        .foregroundStyle(.gray)
                    Text("\(sessionViewModel.totalLaps)")
                        .font(.title2.bold())
                        .foregroundStyle(.white)
                }
                
                Spacer()
                
                VStack(alignment: .trailing, spacing: 4) {
                    Text("GPS Points")
                        .font(.caption)
                        .foregroundStyle(.gray)
                    Text("\(sessionViewModel.lapCoordinates.count)")
                        .font(.title2.bold())
                        .foregroundStyle(.white)
                }
            }
            
            if let session = sessionViewModel.currentSession, !session.lapData.isEmpty {
                Divider()
                
                Text("Lap Times")
                    .font(.caption.bold())
                    .foregroundStyle(.gray)
                
                ForEach(session.lapData) { lap in
                    HStack {
                        Text("Lap \(lap.lapNumber)")
                            .font(.subheadline)
                            .foregroundStyle(.white)
                        
                        Spacer()
                        
                        Text(lap.formattedLapTime)
                            .font(.subheadline.monospaced())
                            .foregroundStyle(lap.lapTime == sessionViewModel.bestLapTime ? .green : .white)
                        
                        if lap.lapTime == sessionViewModel.bestLapTime {
                            Image(systemName: "crown.fill")
                                .font(.caption)
                                .foregroundStyle(.yellow)
                        }
                    }
                }
            }
        }
        .padding()
        .background(Color.white.opacity(0.05))
        .cornerRadius(12)
    }
    
    // MARK: - Control Buttons (US-2.2)
    
    private var controlButtons: some View {
        HStack(spacing: 12) {
            // Cancel Button
            Button {
                showCancelConfirmation = true
            } label: {
                HStack {
                    Image(systemName: "xmark.circle")
                    Text("Cancel")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding()
                .background(Color.gray.opacity(0.3))
                .foregroundStyle(.white)
                .cornerRadius(12)
            }
            
            // Stop & Save Button
            Button {
                sessionViewModel.stopSession()
                showSaveConfirmation = true
            } label: {
                HStack {
                    Image(systemName: "stop.circle.fill")
                    Text("Stop & Save")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding()
                .background(
                    LinearGradient(
                        colors: [.red, .red.opacity(0.8)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .foregroundStyle(.white)
                .cornerRadius(12)
                .shadow(color: .red.opacity(0.5), radius: 10)
            }
            .disabled(sessionViewModel.totalLaps == 0)
        }
        .padding()
        .background(Color.black.opacity(0.9))
    }
    
    // MARK: - Helper Functions
    
    private func makeMapRegion() -> MKCoordinateRegion {
        guard let currentLocation = sessionViewModel.currentLocation else {
            return MKCoordinateRegion(
                center: sessionViewModel.selectedTrack?.startCoordinate ?? CLLocationCoordinate2D(latitude: 0, longitude: 0),
                span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
            )
        }
        
        return MKCoordinateRegion(
            center: currentLocation.coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005)
        )
    }
}

// MARK: - Stat Card Component
struct StatCard: View {
    let title: String
    let value: String
    let icon: String
    var color: Color = .accentColor
    
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(color)
            
            Text(value)
                .font(.title2.bold())
                .foregroundStyle(.white)
            
            Text(title)
                .font(.caption)
                .foregroundStyle(.gray)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(Color.white.opacity(0.05))
        .cornerRadius(12)
    }
}

#Preview {
    LiveRecordingView()
        .environmentObject(SessionViewModel())
}
