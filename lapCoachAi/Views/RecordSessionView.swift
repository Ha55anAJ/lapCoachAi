// RecordSessionView.swift
// LapCoachAI - GPS session recording with track selection (recording foundation)

import SwiftUI
import MapKit
import CoreLocation
import Combine
import UIKit
import SwiftData

struct RecordSessionView: View {
    @EnvironmentObject private var sessionViewModel: SessionViewModel

    @State private var showTrackSelection = false
    @State private var navigateToTelemetry = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 32) {
                // Header
                VStack(spacing: 8) {
                    Image(systemName: "record.circle")
                        .font(.system(size: 60))
                        .foregroundColor(.red)

                    Text("Record Session")
                        .font(.title.bold())
                        .foregroundColor(.white)

                    Text("GPS lap timing with real-time telemetry")
                        .font(.subheadline)
                        .foregroundColor(.gray)
                }
                .padding(.top, 20)

                // Hidden navigation to the live recording HUD, always present so both the Free Ride
                // and the saved-track paths can activate it.
                NavigationLink(destination: LiveTelemetryView(), isActive: $navigateToTelemetry) {
                    EmptyView()
                }
                .hidden()
                .frame(width: 0, height: 0)

                // Track Selection Section
                VStack(spacing: 16) {
                    // A Free Ride track carries no preset coordinate, so only a *real* saved track
                    // (non-nil displayCoordinate) shows the map preview; everything else is a Free Ride.
                    if let track = sessionViewModel.selectedTrack, displayCoordinate(for: track) != nil {
                        // Show selected track with map preview
                        VStack(spacing: 12) {
                            Text("Selected Track")
                                .font(.caption)
                                .foregroundColor(.gray)

                            // Mini map preview
                            Map(coordinateRegion: .constant(MKCoordinateRegion(
                                center: previewCenter(for: track),
                                span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
                            )), annotationItems: previewMarkers(for: track)) { marker in
                                MapAnnotation(coordinate: marker.coordinate) {
                                    VStack {
                                        Image(systemName: "flag.checkered.2.crossed")
                                            .font(.title2)
                                            .foregroundColor(.red)
                                        Text("START")
                                            .font(.caption2.bold())
                                            .foregroundColor(.white)
                                            .padding(2)
                                            .background(Color.red)
                                            .cornerRadius(3)
                                    }
                                }
                            }
                            .frame(height: 200)
                            .cornerRadius(12)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.red, lineWidth: 2)
                            )

                            // Track info
                            VStack(spacing: 8) {
                                Text(track.name)
                                    .font(.headline)
                                    .foregroundColor(.white)

                                Label("Start / finish line", systemImage: "flag.checkered")
                                    .font(.caption)
                                    .foregroundColor(.gray)
                            }
                            .padding()
                            .frame(maxWidth: .infinity)
                            .background(Color.gray.opacity(0.2))
                            .cornerRadius(12)

                            // Change track button
                            Button {
                                showTrackSelection = true
                            } label: {
                                Text("Change Track")
                                    .font(.subheadline)
                                    .foregroundColor(.orange)
                            }
                        }
                    } else {
                        // Primary path: Free Ride — no preset track needed. The start/finish line
                        // auto-anchors at your real position on the first moving GPS fix (a loop → laps).
                        VStack(spacing: 16) {
                            Image(systemName: "location.north.line.fill")
                                .font(.system(size: 44))
                                .foregroundColor(.green)

                            Text("Free Ride")
                                .font(.headline)
                                .foregroundColor(.white)

                            Text("Records your GPS trace and sets the start/finish where you begin. Ride a loop to get lap times.")
                                .font(.caption)
                                .foregroundColor(.gray)
                                .multilineTextAlignment(.center)

                            Button {
                                sessionViewModel.beginFreeRide()
                                sessionViewModel.requestLocationPermission()
                                navigateToTelemetry = true
                            } label: {
                                HStack {
                                    Image(systemName: "play.circle.fill").font(.title)
                                    Text("Start Free Ride").fontWeight(.bold)
                                }
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(
                                    LinearGradient(colors: [.green, .green.opacity(0.8)],
                                                   startPoint: .leading, endPoint: .trailing)
                                )
                                .foregroundColor(.white)
                                .cornerRadius(12)
                            }

                            Button {
                                showTrackSelection = true
                            } label: {
                                Text("Choose a saved track instead")
                                    .font(.subheadline)
                                    .foregroundColor(.orange)
                            }
                        }
                        .padding()
                        .frame(maxWidth: .infinity)
                        .background(Color.gray.opacity(0.2))
                        .cornerRadius(12)
                    }
                }
                .padding(.horizontal)

                Spacer()

                // Start Recording Button
                if let selected = sessionViewModel.selectedTrack, displayCoordinate(for: selected) != nil {
                    VStack(spacing: 16) {
                        Text("Ready to start GPS recording")
                            .font(.caption)
                            .foregroundColor(.gray)

                        Button {
                            sessionViewModel.requestLocationPermission()
                            navigateToTelemetry = true
                        } label: {
                            HStack {
                                Image(systemName: "play.circle.fill")
                                    .font(.title)
                                Text("Start Recording")
                                    .font(.title3.bold())
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(
                                LinearGradient(
                                    colors: [.green, .green.opacity(0.8)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .foregroundColor(.white)
                            .cornerRadius(12)
                            .shadow(color: .green.opacity(0.5), radius: 10)
                        }

                        Text("GPS accuracy is best outdoors with clear sky")
                            .font(.caption2)
                            .foregroundColor(.gray)
                            .multilineTextAlignment(.center)

                        if let error = sessionViewModel.errorMessage {
                            Text(error)
                                .font(.caption)
                                .foregroundColor(.red)
                                .multilineTextAlignment(.center)
                            Button("Open Settings") {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    UIApplication.shared.open(url)
                                }
                            }
                            .font(.caption.bold())
                            .foregroundColor(.orange)
                        }
                    }
                    .padding(.horizontal)
                }

                Spacer()
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showTrackSelection) {
            TrackSelectionSheet()
        }
    }

    // MARK: - Preview helpers (TrackModel-based)

    private func previewCenter(for track: TrackModel) -> CLLocationCoordinate2D {
        displayCoordinate(for: track) ?? CLLocationCoordinate2D(latitude: 0, longitude: 0)
    }

    private func previewMarkers(for track: TrackModel) -> [MapAnnotationItem] {
        guard let coordinate = displayCoordinate(for: track) else { return [] }
        return [MapAnnotationItem(id: "start", coordinate: coordinate, color: .red)]
    }
}

// MARK: - Track Selection Sheet (Inline)
struct TrackSelectionSheet: View {
    @EnvironmentObject private var sessionViewModel: SessionViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var selectedTrack: TrackModel?
    @State private var tracks: [TrackModel] = []

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 16) {
                        ForEach(tracks, id: \.id) { track in
                            TrackRowView(
                                track: track,
                                isSelected: selectedTrack?.id == track.id
                            )
                            .onTapGesture {
                                selectedTrack = track
                            }
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("Select Track")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        sessionViewModel.selectedTrack = selectedTrack
                        dismiss()
                    }
                    .disabled(selectedTrack == nil)
                }
            }
            .onAppear(perform: loadTracks)
        }
    }

    private func loadTracks() {
        let store = TrackStore(context: modelContext)
        store.removeLegacySampleTracks()
        tracks = store.allTracks()
    }
}

struct TrackRowView: View {
    let track: TrackModel
    let isSelected: Bool

    var body: some View {
        HStack {
            Image(systemName: "flag.checkered")
                .font(.title2)
                .foregroundColor(isSelected ? .red : .gray)
                .frame(width: 40)

            VStack(alignment: .leading, spacing: 4) {
                Text(track.name)
                    .font(.headline)
                    .foregroundColor(.white)

                Text("Start / finish line")
                    .font(.caption)
                    .foregroundColor(.gray)
            }

            Spacer()

            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.green)
                    .font(.title2)
            }
        }
        .padding()
        .background(isSelected ? Color.red.opacity(0.2) : Color.gray.opacity(0.2))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isSelected ? Color.red : Color.clear, lineWidth: 2)
        )
    }
}

// MARK: - Live Telemetry View (Landscape Racing HUD)
struct LiveTelemetryView: View {
    @EnvironmentObject private var sessionViewModel: SessionViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var showSaveAlert = false
    @State private var dimLiveMap = false
    @State private var showThermalWarning = false
    // Placeholder center until the first GPS fix; the live map snaps to the rider's real location
    // on `currentLocation` updates (below). No more Apple Park default.
    @State private var region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 0, longitude: 0),
        span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
    )

    var deltaColor: Color {
        if sessionViewModel.bestLapTime == 0 { return .white }
        return sessionViewModel.deltaVsBest < 0 ? .green : .red
    }

    var deltaText: String {
        if sessionViewModel.bestLapTime == 0 { return "--:--" }
        let delta = sessionViewModel.deltaVsBest
        let prefix = delta >= 0 ? "+" : ""
        return prefix + abs(delta).formattedTime()
    }

    private var liveStartLocation: CLLocation? {
        guard let track = sessionViewModel.selectedTrack,
              let coordinate = displayCoordinate(for: track) else { return nil }
        return CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            GeometryReader { geometry in
                HStack(spacing: 0) {
                    // Main telemetry (70%)
                    VStack(spacing: 20) {
                        // Current Lap Time (HUGE)
                        VStack(spacing: 4) {
                            Text("CURRENT LAP")
                                .font(.caption)
                                .foregroundColor(.gray)

                            Text(sessionViewModel.currentLapTime.formattedTime())
                                .font(.system(size: 80, weight: .bold, design: .monospaced))
                                .foregroundColor(.white)
                        }
                        .padding(.top, 20)

                        // Delta & Speed
                        HStack(spacing: 16) {
                            VStack {
                                Text("DELTA")
                                    .font(.caption)
                                    .foregroundColor(.gray)

                                Text(deltaText)
                                    .font(.system(size: 32, weight: .bold, design: .monospaced))
                                    .foregroundColor(deltaColor)
                                    .animation(.easeInOut(duration: 0.3), value: sessionViewModel.deltaVsBest)
                            }

                            Rectangle()
                                .fill(Color.gray.opacity(0.3))
                                .frame(width: 2, height: 40)

                            VStack {
                                Text("SPEED")
                                    .font(.caption)
                                    .foregroundColor(.gray)

                                Text(sessionViewModel.currentSpeed.formattedSpeedKmh())
                                    .font(.system(size: 32, weight: .bold, design: .monospaced))
                                    .foregroundColor(.cyan)
                            }
                        }

                        // Lap Stats
                        HStack(spacing: 40) {
                            StatBox(
                                label: "LAP",
                                value: "\(sessionViewModel.totalLaps)",
                                color: .purple
                            )

                            StatBox(
                                label: "BEST LAP",
                                value: sessionViewModel.bestLapTime > 0 ? sessionViewModel.bestLapTime.formattedTime() : "--:--",
                                color: .green
                            )

                            StatBox(
                                label: "LAST LAP",
                                value: sessionViewModel.lastLapTime > 0 ? sessionViewModel.lastLapTime.formattedTime() : "--:--",
                                color: .orange
                            )
                        }

                        Spacer()

                        // Control Buttons
                        HStack(spacing: 20) {
                            if !sessionViewModel.isRecording {
                                Button {
                                    if let track = sessionViewModel.selectedTrack {
                                        sessionViewModel.startSession(for: track)
                                    }
                                } label: {
                                    HStack {
                                        Image(systemName: "play.fill")
                                        Text("START")
                                            .fontWeight(.bold)
                                    }
                                    .frame(width: 140, height: 50)
                                    .background(Color.green)
                                    .foregroundColor(.black)
                                    .cornerRadius(10)
                                }
                            } else {
                                Button {
                                    sessionViewModel.stopSession()
                                } label: {
                                    HStack {
                                        Image(systemName: "stop.fill")
                                        Text("STOP")
                                            .fontWeight(.bold)
                                    }
                                    .frame(width: 140, height: 50)
                                    .background(Color.red)
                                    .foregroundColor(.white)
                                    .cornerRadius(10)
                                }

                                Button {
                                    showSaveAlert = true
                                } label: {
                                    HStack {
                                        Image(systemName: "square.and.arrow.down")
                                        Text("SAVE")
                                            .fontWeight(.bold)
                                    }
                                    .frame(width: 140, height: 50)
                                    .background(Color.blue)
                                    .foregroundColor(.white)
                                    .cornerRadius(10)
                                }
                                .disabled(sessionViewModel.totalLaps == 0)
                                .opacity(sessionViewModel.totalLaps == 0 ? 0.5 : 1.0)
                            }
                        }
                        .padding(.bottom, 20)
                    }
                    .frame(width: geometry.size.width * 0.7)

                    // Mini Map (30%)
                    VStack(spacing: 8) {
                        Text("GPS TRACE")
                            .font(.caption2)
                            .foregroundColor(.gray)

                        MapView(
                            region: $region,
                            coordinates: sessionViewModel.lapCoordinates,
                            currentLocation: sessionViewModel.currentLocation,
                            startLocation: liveStartLocation
                        )
                        .cornerRadius(12)
                        .padding(8)
                        .opacity(dimLiveMap ? 0.3 : 1.0)
                        .overlay(alignment: .bottom) {
                            if dimLiveMap {
                                Text("Map dimmed — device hot")
                                    .font(.caption2)
                                    .foregroundColor(.orange)
                                    .padding(6)
                            }
                        }
                    }
                    .frame(width: geometry.size.width * 0.3)
                    .background(Color.gray.opacity(0.2))
                }
            }
        }
        .navigationBarHidden(true)
        .statusBar(hidden: true)
        .overlay(alignment: .top) {
            if showThermalWarning {
                Text("Phone is overheating — recording continues, but move it out of direct sun")
                    .font(.caption.bold())
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(10)
                    .background(Color.orange.opacity(0.9))
                    .cornerRadius(10)
                    .padding(.top, 8)
            }
        }
        .alert("Save Session?", isPresented: $showSaveAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Save") {
                Task {
                    await sessionViewModel.saveSession()
                    dismiss()
                }
            }
        } message: {
            Text("Save this session with \(sessionViewModel.totalLaps) laps?")
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            dimLiveMap = shouldDimLiveMap(for: ProcessInfo.processInfo.thermalState)
            showThermalWarning = shouldWarnUser(for: ProcessInfo.processInfo.thermalState)
            if let track = sessionViewModel.selectedTrack,
               let coordinate = displayCoordinate(for: track) {
                region.center = coordinate
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            dimLiveMap = shouldDimLiveMap(for: ProcessInfo.processInfo.thermalState)
            showThermalWarning = shouldWarnUser(for: ProcessInfo.processInfo.thermalState)
        }
        .onChange(of: sessionViewModel.currentLocation) { _, newLocation in
            guard !dimLiveMap, let location = newLocation else { return }
            region.center = location.coordinate
        }
    }
}

// MARK: - Stat Box Component
struct StatBox: View {
    let label: String
    let value: String
    let color: Color

    var body: some View {
        VStack(spacing: 4) {
            Text(label)
                .font(.caption2)
                .foregroundColor(.gray)

            Text(value)
                .font(.system(size: 20, weight: .bold, design: .monospaced))
                .foregroundColor(color)
        }
        .frame(width: 120)
        .padding(.vertical, 12)
        .background(Color.gray.opacity(0.2))
        .cornerRadius(8)
    }
}

// MARK: - Map View Component
struct MapView: View {
    @Binding var region: MKCoordinateRegion
    let coordinates: [CLLocationCoordinate2D]
    let currentLocation: CLLocation?
    let startLocation: CLLocation?

    var body: some View {
        Map(coordinateRegion: $region, annotationItems: mapAnnotations()) { item in
            MapAnnotation(coordinate: item.coordinate) {
                Circle()
                    .fill(item.color)
                    .frame(width: 12, height: 12)
                    .overlay(
                        Circle()
                            .stroke(Color.white, lineWidth: 2)
                    )
            }
        }
    }

    private func mapAnnotations() -> [MapAnnotationItem] {
        var items: [MapAnnotationItem] = []

        if let start = startLocation {
            items.append(MapAnnotationItem(
                id: "start",
                coordinate: start.coordinate,
                color: .green
            ))
        }

        if let current = currentLocation {
            items.append(MapAnnotationItem(
                id: "current",
                coordinate: current.coordinate,
                color: .red
            ))
        }

        return items
    }
}

struct MapAnnotationItem: Identifiable {
    let id: String
    let coordinate: CLLocationCoordinate2D
    let color: Color
}

#Preview {
    NavigationStack {
        RecordSessionView()
            .environmentObject(SessionViewModel())
    }
}
