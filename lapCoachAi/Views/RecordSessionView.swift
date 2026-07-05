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

                            // SP4: last session's coaching, surfaced before the next run.
                            PreSessionBriefingView(container: PersistenceController.shared.container,
                                                   userId: FirebaseManager.shared.userId)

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

// MARK: - Live Telemetry View (glanceable recording HUD)
struct LiveTelemetryView: View {
    @EnvironmentObject private var sessionViewModel: SessionViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var dimLiveMap = false
    @State private var showThermalWarning = false
    @State private var showDiscardConfirm = false
    // Placeholder center until the first GPS fix; the live map snaps to the rider's real location
    // on `currentLocation` updates (below).
    @State private var region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 0, longitude: 0),
        span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
    )

    private var liveStartLocation: CLLocation? {
        guard let track = sessionViewModel.selectedTrack,
              let coordinate = displayCoordinate(for: track) else { return nil }
        return CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    private var speedKmh: String { String(Int((sessionViewModel.currentSpeed * 3.6).rounded())) }
    private var distanceKm: String { String(format: "%.2f", sessionViewModel.totalDistance / 1000) }
    private var hasLaps: Bool { sessionViewModel.totalLaps > 0 }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 14) {
                // REC status + elapsed
                HStack(spacing: 8) {
                    Circle()
                        .fill(sessionViewModel.isRecording ? Color.red : Color.gray)
                        .frame(width: 12, height: 12)
                    Text(sessionViewModel.isRecording ? "REC" : "READY")
                        .font(.caption.bold())
                        .foregroundColor(sessionViewModel.isRecording ? .red : .gray)
                    Spacer()
                    Text(sessionViewModel.currentLapTime.formattedTime())
                        .font(.system(size: 24, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                }
                .padding(.horizontal)
                .padding(.top, 8)

                // SPEED — the primary glanceable metric
                VStack(spacing: -4) {
                    Text(speedKmh)
                        .font(.system(size: 130, weight: .heavy, design: .rounded))
                        .foregroundColor(.cyan)
                        .monospacedDigit()
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                    Text("KM/H").font(.headline).foregroundColor(.gray)
                }

                // DISTANCE + ELAPSED / LAP TIME
                HStack(spacing: 0) {
                    metric("DISTANCE", distanceKm, unit: "km", color: .white)
                    Divider().frame(height: 44).overlay(Color.gray.opacity(0.4))
                    metric(hasLaps ? "LAP TIME" : "ELAPSED",
                           sessionViewModel.currentLapTime.formattedTime(), unit: "", color: .white)
                }

                // Laps + best (only once laps exist)
                if hasLaps {
                    HStack(spacing: 0) {
                        metric("LAPS", "\(sessionViewModel.totalLaps)", unit: "", color: .purple)
                        Divider().frame(height: 44).overlay(Color.gray.opacity(0.4))
                        metric("BEST",
                               sessionViewModel.bestLapTime > 0 ? sessionViewModel.bestLapTime.formattedTime() : "--:--",
                               unit: "", color: .green)
                    }
                }

                // Live map
                MapView(region: $region,
                        coordinates: sessionViewModel.lapCoordinates,
                        currentLocation: sessionViewModel.currentLocation,
                        startLocation: liveStartLocation)
                    .frame(minHeight: 150)
                    .cornerRadius(12)
                    .opacity(dimLiveMap ? 0.3 : 1.0)
                    .padding(.horizontal)

                if let error = sessionViewModel.errorMessage {
                    Text(error).font(.caption).foregroundColor(.red)
                        .multilineTextAlignment(.center).padding(.horizontal)
                }

                Spacer(minLength: 0)

                // Single primary action: Finish & Save (always available — saves the ride, laps or not).
                Button {
                    Task {
                        await sessionViewModel.saveSession()
                        dismiss()
                    }
                } label: {
                    Text("Finish & Save")
                        .font(.title2.bold())
                        .frame(maxWidth: .infinity)
                        .frame(height: 60)
                        .background(Color.green)
                        .foregroundColor(.black)
                        .cornerRadius(14)
                }
                .padding(.horizontal)

                Button(role: .destructive) {
                    showDiscardConfirm = true
                } label: {
                    Text("Discard").font(.subheadline).foregroundColor(.red)
                }
                .padding(.bottom, 6)
            }
        }
        .navigationBarBackButtonHidden(true)
        .overlay(alignment: .top) {
            if showThermalWarning {
                Text("Phone is hot — recording continues; move it out of direct sun")
                    .font(.caption.bold())
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(10)
                    .background(Color.orange.opacity(0.9))
                    .cornerRadius(10)
                    .padding(.top, 8)
            }
        }
        .confirmationDialog("Discard this ride?", isPresented: $showDiscardConfirm, titleVisibility: .visible) {
            Button("Discard", role: .destructive) {
                sessionViewModel.cancelSession()
                dismiss()
            }
            Button("Keep recording", role: .cancel) { }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            dimLiveMap = shouldDimLiveMap(for: ProcessInfo.processInfo.thermalState)
            showThermalWarning = shouldWarnUser(for: ProcessInfo.processInfo.thermalState)
            // One-tap: begin recording immediately on entering the live screen (from either entry path).
            if !sessionViewModel.isRecording, let track = sessionViewModel.selectedTrack {
                sessionViewModel.requestLocationPermission()
                sessionViewModel.startSession(for: track)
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

    @ViewBuilder
    private func metric(_ label: String, _ value: String, unit: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(label).font(.caption2).foregroundColor(.gray)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.system(size: 34, weight: .bold, design: .monospaced)).foregroundColor(color)
                if !unit.isEmpty { Text(unit).font(.caption).foregroundColor(.gray) }
            }
        }
        .frame(maxWidth: .infinity)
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
