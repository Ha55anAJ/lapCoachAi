// RecordSessionView.swift
// LapCoachAI - GPS session recording with track selection (recording foundation)
// UI revamp: instrument-grade Live HUD + record entry on the Theme design system.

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

    private var savedTrack: TrackModel? {
        guard let track = sessionViewModel.selectedTrack, displayCoordinate(for: track) != nil else { return nil }
        return track
    }

    var body: some View {
        ZStack {
            Theme.Palette.ink.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 20) {
                    header

                    // Always-present hidden link to the live HUD (both entry paths activate it).
                    NavigationLink(destination: LiveTelemetryView(), isActive: $navigateToTelemetry) {
                        EmptyView()
                    }
                    .hidden()
                    .frame(width: 0, height: 0)

                    if let track = savedTrack {
                        savedTrackCard(track)
                    } else {
                        freeRideCard
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 32)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showTrackSelection) {
            TrackSelectionSheet()
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().fill(Theme.Palette.loss.opacity(0.14)).frame(width: 74, height: 74)
                Image(systemName: "record.circle.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(Theme.Palette.loss)
            }
            Text("Record")
                .font(Theme.Typo.display(28, .bold))
                .foregroundStyle(Theme.Palette.text)
            Text("GPS lap timing with real-time telemetry")
                .font(Theme.Typo.body(14))
                .foregroundStyle(Theme.Palette.muted)
        }
        .padding(.top, 8)
    }

    // MARK: Film-this-run toggle (SP5 phone capture)

    private var filmToggle: some View {
        Toggle(isOn: $sessionViewModel.filmThisRun) {
            HStack(spacing: 10) {
                Image(systemName: "video.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.Palette.live)
                    .frame(width: 34, height: 34)
                    .background(Theme.Palette.elevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Film this run")
                        .font(Theme.Typo.body(13.5, .semibold))
                        .foregroundStyle(Theme.Palette.text)
                    Text("Rear camera, auto-synced for review & AI")
                        .font(Theme.Typo.body(11))
                        .foregroundStyle(Theme.Palette.muted)
                }
            }
        }
        .tint(Theme.Palette.accent)
    }

    private var voiceToggle: some View {
        Toggle(isOn: $sessionViewModel.voiceCoach) {
            HStack(spacing: 10) {
                Image(systemName: "waveform")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.Palette.live)
                    .frame(width: 34, height: 34)
                    .background(Theme.Palette.elevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Voice coach")
                        .font(Theme.Typo.body(13.5, .semibold))
                        .foregroundStyle(Theme.Palette.text)
                    Text("Speaks each lap time and the gap to your best")
                        .font(Theme.Typo.body(11))
                        .foregroundStyle(Theme.Palette.muted)
                }
            }
        }
        .tint(Theme.Palette.accent)
    }

    // MARK: Free Ride (primary path)

    private var freeRideCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "location.north.line.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Theme.Palette.live)
                    .frame(width: 42, height: 42)
                    .background(Theme.Palette.elevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Free Ride").font(Theme.Typo.display(18, .bold)).foregroundStyle(Theme.Palette.text)
                    Text("No track needed — we set the start/finish where you begin.")
                        .font(Theme.Typo.body(12.5)).foregroundStyle(Theme.Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Text("Ride a loop and cross your start line again to get lap times.")
                .font(Theme.Typo.body(13)).foregroundStyle(Theme.Palette.muted)
                .fixedSize(horizontal: false, vertical: true)

            // SP4: last session's coaching, surfaced before the next run.
            PreSessionBriefingView(container: PersistenceController.shared.container,
                                   userId: FirebaseManager.shared.userId)

            filmToggle
            voiceToggle

            Button {
                sessionViewModel.beginFreeRide()
                sessionViewModel.requestLocationPermission()
                navigateToTelemetry = true
            } label: {
                Label("Start Free Ride", systemImage: "play.circle.fill")
            }
            .buttonStyle(PrimaryButtonStyle())

            Button { showTrackSelection = true } label: {
                Text("Choose a saved track instead")
                    .font(Theme.Typo.body(13.5, .semibold))
                    .foregroundStyle(Theme.Palette.accent)
                    .frame(maxWidth: .infinity)
            }
        }
        .lcCard(padding: 16)
    }

    // MARK: Saved track path

    private func savedTrackCard(_ track: TrackModel) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Selected track").microlabel()

            Map(coordinateRegion: .constant(MKCoordinateRegion(
                center: previewCenter(for: track),
                span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
            )), annotationItems: previewMarkers(for: track)) { marker in
                MapAnnotation(coordinate: marker.coordinate) {
                    Image(systemName: "flag.checkered.2.crossed")
                        .font(.title3)
                        .foregroundStyle(Theme.Palette.accent)
                        .padding(6)
                        .background(Theme.Palette.carbon, in: Circle())
                }
            }
            .frame(height: 190)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(Theme.Palette.hairline, lineWidth: 1))

            HStack(spacing: 10) {
                Image(systemName: "flag.checkered").foregroundStyle(Theme.Palette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.name).font(Theme.Typo.display(16, .semibold)).foregroundStyle(Theme.Palette.text)
                    Text("Start / finish line").font(Theme.Typo.body(12)).foregroundStyle(Theme.Palette.muted)
                }
                Spacer()
                Button("Change") { showTrackSelection = true }
                    .font(Theme.Typo.body(13, .semibold))
                    .foregroundStyle(Theme.Palette.accent)
            }

            filmToggle
            voiceToggle

            Button {
                sessionViewModel.requestLocationPermission()
                navigateToTelemetry = true
            } label: {
                Label("Start Recording", systemImage: "play.circle.fill")
            }
            .buttonStyle(PrimaryButtonStyle())

            Text("GPS accuracy is best outdoors with a clear view of the sky.")
                .font(Theme.Typo.body(12)).foregroundStyle(Theme.Palette.muted)
                .frame(maxWidth: .infinity, alignment: .center)
                .multilineTextAlignment(.center)

            if let error = sessionViewModel.errorMessage {
                VStack(spacing: 8) {
                    Text(error)
                        .font(Theme.Typo.body(12.5)).foregroundStyle(Theme.Palette.loss)
                        .multilineTextAlignment(.center)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }
        }
        .lcCard(padding: 16)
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
                Theme.Palette.ink.ignoresSafeArea()

                if tracks.isEmpty {
                    ContentUnavailableView {
                        Label("No saved tracks", systemImage: "flag.slash")
                    } description: {
                        Text("Record a Free Ride first — we'll remember its start/finish line.")
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 12) {
                            ForEach(tracks, id: \.id) { track in
                                TrackRowView(track: track, isSelected: selectedTrack?.id == track.id)
                                    .onTapGesture { selectedTrack = track }
                            }
                        }
                        .padding(18)
                    }
                }
            }
            .navigationTitle("Select Track")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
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
        HStack(spacing: 12) {
            Image(systemName: "flag.checkered")
                .font(.title3)
                .foregroundStyle(isSelected ? Theme.Palette.accent : Theme.Palette.muted)
                .frame(width: 36)

            VStack(alignment: .leading, spacing: 3) {
                Text(track.name)
                    .font(Theme.Typo.display(15, .semibold))
                    .foregroundStyle(Theme.Palette.text)
                Text("Start / finish line")
                    .font(Theme.Typo.body(12))
                    .foregroundStyle(Theme.Palette.muted)
            }

            Spacer()

            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.Palette.accent)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            .fill(isSelected ? Theme.Palette.accent.opacity(0.12) : Theme.Palette.carbon))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            .strokeBorder(isSelected ? Theme.Palette.accent : Theme.Palette.hairline, lineWidth: isSelected ? 1.5 : 1))
    }
}

// MARK: - Live Telemetry View (glanceable recording HUD)
struct LiveTelemetryView: View {
    @EnvironmentObject private var sessionViewModel: SessionViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var dimLiveMap = false
    @State private var showThermalWarning = false
    @State private var showDiscardConfirm = false
    @State private var pulse = false
    @State private var isSaving = false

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
            Theme.Palette.ink.ignoresSafeArea()

            VStack(spacing: 14) {
                topBand
                phaseBanner
                speedHero
                metricBand
                liveMap
                if let error = sessionViewModel.errorMessage {
                    Text(error)
                        .font(Theme.Typo.body(12.5))
                        .foregroundStyle(Theme.Palette.loss)
                        .multilineTextAlignment(.center)
                }
                actions
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 8)
        }
        .environment(\.colorScheme, .dark)   // instrument dark-lock for glanceability outdoors
        .navigationBarBackButtonHidden(true)
        .overlay(alignment: .top) { thermalBanner }
        .confirmationDialog("Discard this ride?", isPresented: $showDiscardConfirm, titleVisibility: .visible) {
            Button("Discard", role: .destructive) {
                sessionViewModel.cancelSession()
                dismiss()
            }
            Button("Keep recording", role: .cancel) { }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            pulse = true
            dimLiveMap = shouldDimLiveMap(for: ProcessInfo.processInfo.thermalState)
            showThermalWarning = shouldWarnUser(for: ProcessInfo.processInfo.thermalState)
            if !sessionViewModel.isRecording, let track = sessionViewModel.selectedTrack {
                sessionViewModel.requestLocationPermission()
                sessionViewModel.startSession(for: track)
            }
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            dimLiveMap = shouldDimLiveMap(for: ProcessInfo.processInfo.thermalState)
            showThermalWarning = shouldWarnUser(for: ProcessInfo.processInfo.thermalState)
        }
    }

    // MARK: Top band — REC state + GPS accuracy

    private var topBand: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Circle()
                    .fill(sessionViewModel.isRecording ? Theme.Palette.loss : Theme.Palette.muted)
                    .frame(width: 9, height: 9)
                    .opacity(sessionViewModel.isRecording && pulse ? 0.35 : 1)
                    .animation(sessionViewModel.isRecording
                               ? .easeInOut(duration: 0.85).repeatForever(autoreverses: true)
                               : .default, value: pulse)
                Text(sessionViewModel.isRecording ? "REC" : "READY")
                    .font(Theme.Typo.body(11, .heavy))
                    .tracking(1.4)
                    .foregroundStyle(sessionViewModel.isRecording ? Theme.Palette.loss : Theme.Palette.muted)
                if hasLaps {
                    Text("· LAP \(sessionViewModel.totalLaps)")
                        .font(Theme.Typo.mono(11, .bold))
                        .foregroundStyle(Theme.Palette.muted)
                }
            }
            Spacer()
            // REC means telemetry; the camera gets its own truthful indicator.
            if sessionViewModel.isFilming {
                Pill(text: "FILMING", kind: .live)
            } else if sessionViewModel.filmThisRun && sessionViewModel.isRecording {
                Pill(text: "NO CAM", kind: .warn)
            }
            Pill(text: gpsAccuracy.text, kind: gpsAccuracy.kind)
        }
    }

    private var gpsAccuracy: (text: String, kind: Pill.Kind) {
        guard let acc = sessionViewModel.currentLocation?.horizontalAccuracy, acc >= 0 else {
            return ("GPS…", .warn)
        }
        let kind: Pill.Kind = acc <= 8 ? .gain : (acc <= 20 ? .warn : .loss)
        return (String(format: "±%.1fm", acc), kind)
    }

    // MARK: Phase banner — always says what the app is doing right now

    private enum RunPhase { case starting, acquiringGPS, waitingForMotion, outLap, racing }

    private var runPhase: RunPhase {
        if !sessionViewModel.isRecording { return .starting }
        let acc = sessionViewModel.currentLocation?.horizontalAccuracy ?? -1
        if acc < 0 || acc > 25 { return .acquiringGPS }
        if !sessionViewModel.lapTimingArmed { return .waitingForMotion }
        if !hasLaps { return .outLap }
        return .racing
    }

    @ViewBuilder private var phaseBanner: some View {
        switch runPhase {
        case .starting:
            phaseChip(spinner: true, text: "Starting session…")
        case .acquiringGPS:
            phaseChip(spinner: true, text: "Acquiring GPS — a clear view of the sky helps")
        case .waitingForMotion:
            phaseChip(icon: "location.north.line.fill", text: "Get moving — your start line drops where you begin")
        case .outLap:
            phaseChip(icon: "flag.checkered", text: "Out lap — cross your start line to begin lap 1")
        case .racing:
            EmptyView()   // racing: the numbers speak for themselves
        }
    }

    private func phaseChip(spinner: Bool = false, icon: String? = nil, text: String) -> some View {
        HStack(spacing: 8) {
            if spinner {
                ProgressView().controlSize(.small).tint(Theme.Palette.live)
            } else if let icon {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.Palette.live)
            }
            Text(text)
                .font(Theme.Typo.body(12, .semibold))
                .foregroundStyle(Theme.Palette.live)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 13).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Palette.live.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    // MARK: Speed hero

    private var speedHero: some View {
        VStack(spacing: 0) {
            Text(speedKmh)
                .font(.system(size: 116, weight: .heavy, design: .monospaced))
                .foregroundStyle(Theme.Palette.live)
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            Text("KM/H")
                .font(Theme.Typo.body(13, .bold))
                .tracking(1.6)
                .foregroundStyle(Theme.Palette.live)
        }
        .padding(.top, 4)
    }

    // MARK: Metric band

    private var metricCells: [(label: String, value: String, unit: String, tint: Color)] {
        var cells: [(String, String, String, Color)] = [
            (hasLaps ? "LAP TIME" : "ELAPSED", sessionViewModel.currentLapTime.formattedTime(), "", Theme.Palette.text),
            ("DIST", distanceKm, "km", Theme.Palette.text)
        ]
        if hasLaps {
            // Live delta of the running lap vs session best — the glance that matters mid-lap.
            if sessionViewModel.bestLapTime > 0 {
                let d = sessionViewModel.deltaVsBest
                cells.append(("Δ BEST", String(format: "%+.1f", d), "",
                              d <= 0 ? Theme.Palette.gain : Theme.Palette.loss))
            }
            let best = sessionViewModel.bestLapTime > 0 ? sessionViewModel.bestLapTime.formattedTime() : "--:--"
            cells.append(("BEST", best, "", Theme.Palette.accent))
        }
        return cells.map { ($0.0, $0.1, $0.2, $0.3) }
    }

    private var metricBand: some View {
        HStack(spacing: 0) {
            ForEach(Array(metricCells.enumerated()), id: \.offset) { idx, cell in
                if idx > 0 {
                    Rectangle().fill(Theme.Palette.hairline).frame(width: 1, height: 34)
                }
                metricCell(cell.label, cell.value, cell.unit, cell.tint)
            }
        }
        .lcCard(padding: 14)
    }

    private func metricCell(_ label: String, _ value: String, _ unit: String, _ tint: Color) -> some View {
        VStack(spacing: 4) {
            Text(label).microlabel()
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(Theme.Typo.mono(20, .semibold))
                    .foregroundStyle(tint)
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                if !unit.isEmpty {
                    Text(unit).font(Theme.Typo.body(10)).foregroundStyle(Theme.Palette.muted)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Live map

    private var liveMap: some View {
        MapView(coordinates: sessionViewModel.lapCoordinates,
                currentLocation: sessionViewModel.currentLocation,
                startLocation: liveStartLocation)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(Theme.Palette.hairline, lineWidth: 1))
            .opacity(dimLiveMap ? 0.3 : 1)
    }

    // MARK: Actions

    private var actions: some View {
        VStack(spacing: 10) {
            Button {
                guard !isSaving else { return }
                isSaving = true
                Task {
                    await sessionViewModel.saveSession()
                    isSaving = false
                    dismiss()
                }
            } label: {
                if isSaving {
                    HStack(spacing: 8) {
                        ProgressView().tint(Theme.Palette.accentInk)
                        Text("Saving…")
                    }
                } else {
                    Text("Finish & Save")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(isSaving)

            Button(role: .destructive) { showDiscardConfirm = true } label: {
                Text("Discard")
                    .font(Theme.Typo.body(14, .semibold))
                    .foregroundStyle(Theme.Palette.muted)
            }
            .disabled(isSaving)
        }
    }

    @ViewBuilder private var thermalBanner: some View {
        if showThermalWarning {
            Text("Phone is hot — recording continues; move it out of direct sun")
                .font(Theme.Typo.body(12, .semibold))
                .foregroundStyle(Theme.Palette.warn)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Theme.Palette.warn.opacity(0.16), in: Capsule())
                .padding(.horizontal, 24)
                .padding(.top, 8)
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
            Text(label).microlabel()
            Text(value)
                .font(Theme.Typo.mono(20, .semibold))
                .foregroundStyle(color)
        }
        .frame(width: 120)
        .padding(.vertical, 12)
        .lcCard(padding: 0)
    }
}

// MARK: - Map View Component (live GPS trace)
struct MapView: View {
    let coordinates: [CLLocationCoordinate2D]
    let currentLocation: CLLocation?
    let startLocation: CLLocation?

    @State private var position: MapCameraPosition = .automatic

    var body: some View {
        Map(position: $position) {
            if coordinates.count > 1 {
                MapPolyline(coordinates: coordinates)
                    .stroke(Theme.Palette.accent,
                            style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
            if let start = startLocation {
                Annotation("", coordinate: start.coordinate) {
                    Circle().fill(Theme.Palette.gain).frame(width: 11, height: 11)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                }
            }
            if let current = currentLocation {
                Annotation("", coordinate: current.coordinate) {
                    Circle().fill(Theme.Palette.live).frame(width: 15, height: 15)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
                        .shadow(color: Theme.Palette.live.opacity(0.6), radius: 5)
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .onAppear { follow(currentLocation) }
        .onChange(of: currentLocation) { _, loc in follow(loc) }
    }

    private func follow(_ loc: CLLocation?) {
        guard let loc else { return }
        withAnimation(.easeInOut(duration: 0.4)) {
            position = .camera(MapCamera(centerCoordinate: loc.coordinate, distance: 500))
        }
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
