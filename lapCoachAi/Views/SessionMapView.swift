// SessionMapView.swift
// LapCoachAI (SP2) — Session Map analysis screen: satellite base, speed-colored
// racing line, sector-gate markers, a subdued lap-vs-lap overlay, and an animated
// replay play head. All geometry comes from stored .lct via the analysis view model.

import SwiftUI
import MapKit
import CoreLocation
import SwiftData
import UniformTypeIdentifiers

// MARK: - Pure readout helper (unit-tested)

/// Formats the live replay readout (speed + current sector). Pure and non-isolated
/// so it is trivially unit-testable; the view layer only strings these together.
enum ReplayReadout {
    /// A live speed in m/s as a whole-number km/h readout, e.g. 10 → "36 km/h".
    /// A negative (invalid) speed renders as "— km/h".
    static func speedText(metersPerSecond speed: Double) -> String {
        guard speed >= 0 else { return "— km/h" }
        return "\(Int((speed * 3.6).rounded())) km/h"
    }

    /// Maps a 0-based sector index to a 1-based display label, clamped to S1…S3.
    static func sectorText(_ sector: Int) -> String {
        let clamped = min(max(sector, 0), 2)
        return "S\(clamped + 1)"
    }
}

// MARK: - Screen entry point

/// Pushed from `SessionDetailView` (Task 13) when the session is finalized and has a
/// trace. Owns the analysis view model + replay controller and renders one branch per
/// `LoadState`. The frozen init is `init(session:)`; the ModelContainer the view model
/// needs is sourced from the environment and forwarded to a private content view.
struct SessionMapView: View {
    private let session: LapSession
    @Environment(\.modelContext) private var modelContext

    init(session: LapSession) {
        self.session = session
    }

    var body: some View {
        SessionMapContentView(session: session, container: modelContext.container)
    }
}

/// Owns the `@StateObject`s. Split out so `SessionMapView.init` can stay `init(session:)`
/// while still constructing the view model with a container from the environment.
private struct SessionMapContentView: View {
    private let session: LapSession
    private let container: ModelContainer
    @StateObject private var viewModel: SessionAnalysisViewModel
    @StateObject private var replay = ReplayController()
    @State private var showImporter = false
    @State private var videoReloadToken = 0

    init(session: LapSession, container: ModelContainer) {
        self.session = session
        self.container = container
        _viewModel = StateObject(
            wrappedValue: SessionAnalysisViewModel(session: session, container: container)
        )
    }

    var body: some View {
        content
            .navigationTitle("Session Map")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { viewModel.load() }
            // Load the replay head once analysis is ready…
            .onChange(of: viewModel.state) { _, newState in
                if newState == .ready, let lap = viewModel.renderedLap {
                    replay.load(lap)
                }
            }
            // …and re-load (which pauses + resets t to the new lapStart) on lap switch.
            .onChange(of: viewModel.selectedLapNumber) { _, _ in
                if let lap = viewModel.renderedLap { replay.load(lap) }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .loading:
            ProgressView("Analyzing…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .noTelemetry:
            ContentUnavailableView(
                "Telemetry Unavailable",
                systemImage: "externaldrive.badge.xmark",
                description: Text("Telemetry unavailable for this session.")
            )

        case .noAnalyzableLap:
            ContentUnavailableView(
                "Not Enough Lap Data",
                systemImage: "flag.slash",
                description: Text("Not enough lap data to analyze.")
            )

        case .error(let message):
            ContentUnavailableView(
                "Analysis Failed",
                systemImage: "exclamationmark.triangle",
                description: Text(message)
            )

        case .ready:
            if let rendered = viewModel.renderedLap {
                readyContent(rendered)
            } else {
                // Ready with no geometry shouldn't occur, but degrade rather than crash.
                ContentUnavailableView(
                    "Not Enough Lap Data",
                    systemImage: "flag.slash",
                    description: Text("Not enough lap data to analyze.")
                )
            }
        }
    }

    // MARK: Ready screen

    /// The replay head's along-track station for the delta head rule (nil when there is no delta).
    private var headStation: Double? {
        guard viewModel.lapDelta != nil else { return nil }
        return viewModel.headStation(atSessionTime: replay.t)
    }

    private func readyContent(_ rendered: RenderedLap) -> some View {
        ScrollView {
            VStack(spacing: 12) {
                lapPicker

                TrackMapView(
                    rendered: rendered,
                    comparison: viewModel.comparisonRendered,
                    replayPoint: replay.current,
                    buckets: 7
                )
                .frame(minHeight: 320)
                .clipShape(RoundedRectangle(cornerRadius: 12))

                readout

                transportControls(rendered)

                SpeedTraceChart(lap: rendered, replay: replay)

                sectorTable

                CornerBreakdownView(viewModel: viewModel)

                DeltaStripChart(delta: viewModel.lapDelta, headStation: headStation)

                Group {
                    TractionCircleView(dyn: viewModel.referenceDyn, fit: viewModel.tractionFit)

                    NavigationLink {
                        CoachingView(session: session, analysis: viewModel, container: container)
                    } label: {
                        Label("Coaching", systemImage: "brain.head.profile")
                            .font(.headline)
                            .foregroundStyle(Color.racingBlue)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.gray.opacity(0.15))
                            .cornerRadius(12)
                    }

                    videoSection
                }
            }
            .padding()
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [UTType.movie], allowsMultipleSelection: false) { result in
            guard case let .success(urls) = result, let picked = urls.first else { return }
            let didAccess = picked.startAccessingSecurityScopedResource()
            Task {
                defer { if didAccess { picked.stopAccessingSecurityScopedResource() } }
                if let imp = await VideoImporter.importClip(from: picked, sessionAnchorWallEpoch: session.anchorWallEpoch) {
                    VideoLibrary(context: container.mainContext).set(
                        sessionId: session.id, relativePath: imp.relativePath, offsetSeconds: imp.offset,
                        durationSeconds: imp.duration, source: imp.source, aligned: imp.aligned)
                    videoReloadToken += 1
                }
            }
        }
    }

    /// Video review / import / align (SP5). One clip per session; review reuses the replay head.
    @ViewBuilder private var videoSection: some View {
        let _ = videoReloadToken   // re-render after an import/align
        let lib = VideoLibrary(context: container.mainContext)
        if let clip = lib.clip(forSession: session.id), let url = lib.resolveURL(clip) {
            VideoReviewPanel(url: url, offset: clip.offsetSeconds, duration: clip.durationSeconds, replay: replay)
            NavigationLink {
                VideoAlignView(url: url, duration: clip.durationSeconds, replay: replay) { newOffset in
                    lib.set(sessionId: session.id, relativePath: clip.relativePath, offsetSeconds: newOffset,
                            durationSeconds: clip.durationSeconds, source: clip.source, aligned: true)
                    videoReloadToken += 1
                }
            } label: {
                Label(clip.aligned ? "Re-align video" : "Align video — not synced yet",
                      systemImage: "slider.horizontal.3")
                    .font(.subheadline).foregroundStyle(.orange)
            }
        } else {
            Button { showImporter = true } label: {
                Label("Add video", systemImage: "video.badge.plus")
                    .font(.headline).foregroundStyle(Color.racingBlue)
                    .frame(maxWidth: .infinity).padding()
                    .background(Color.gray.opacity(0.15)).cornerRadius(12)
            }
        }
    }

    private var lapPicker: some View {
        // Selection routes through `select(lapNumber:)` so the VM rebuilds the
        // RenderedLap + comparison; a plain binding to selectedLapNumber would not.
        Picker("Lap", selection: Binding(
            get: { viewModel.selectedLapNumber ?? viewModel.laps.first?.lapNumber ?? 0 },
            set: { viewModel.select(lapNumber: $0) }
        )) {
            ForEach(viewModel.laps, id: \.lapNumber) { lap in
                Text("Lap \(lap.lapNumber)").tag(lap.lapNumber)
            }
        }
        .pickerStyle(.menu)
    }

    private var readout: some View {
        let point = replay.current
        return HStack(spacing: 32) {
            VStack(spacing: 2) {
                Text("SPEED").font(.caption2).foregroundStyle(.secondary)
                Text(ReplayReadout.speedText(metersPerSecond: point?.speed ?? -1))
                    .font(.title3.monospacedDigit().bold())
            }
            VStack(spacing: 2) {
                Text("SECTOR").font(.caption2).foregroundStyle(.secondary)
                Text(point.map { ReplayReadout.sectorText($0.sector) } ?? "—")
                    .font(.title3.monospacedDigit().bold())
            }
            if let compLap = viewModel.comparisonLapNumber {
                VStack(spacing: 2) {
                    Text("VS LAP").font(.caption2).foregroundStyle(.secondary)
                    Text("\(compLap)")
                        .font(.title3.monospacedDigit().bold())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func transportControls(_ rendered: RenderedLap) -> some View {
        // Defensive: an analyzable lap always has lapStart < lapEnd, but keep the
        // Slider range non-empty regardless.
        let upper = max(rendered.lapEnd, rendered.lapStart + 0.001)
        return VStack(spacing: 8) {
            Slider(
                value: Binding(get: { replay.t }, set: { replay.seek(to: $0) }),
                in: rendered.lapStart...upper
            )
            HStack(spacing: 20) {
                Button {
                    replay.isPlaying ? replay.pause() : replay.play()
                } label: {
                    Image(systemName: replay.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.largeTitle)
                }

                Button {
                    replay.rate = (replay.rate == 1 ? 2 : 1)   // 1× / 2× only
                } label: {
                    Text(replay.rate == 1 ? "1×" : "2×")
                        .font(.headline.monospaced())
                        .frame(width: 44, height: 32)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                }

                Spacer()

                Text(replay.t.formattedTime())
                    .font(.body.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Sector-time table (SP2's quantitative lap-vs-lap comparison)

    private var sectorTable: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SECTOR TIMES").font(.caption2).foregroundStyle(.secondary)
            ForEach(viewModel.sectorTable, id: \.lap) { row in
                HStack {
                    Text("Lap \(row.lap)").frame(width: 64, alignment: .leading)
                    sectorCell(row.times.s1)
                    sectorCell(row.times.s2)
                    sectorCell(row.times.s3)
                }
                .font(.caption.monospacedDigit())
            }
            if let ideal = viewModel.idealLap {
                Divider()
                HStack {
                    Text("Ideal").frame(width: 64, alignment: .leading)
                    sectorCell(ideal.s1)
                    sectorCell(ideal.s2)
                    sectorCell(ideal.s3)
                }
                .font(.caption.monospacedDigit().bold())
                .foregroundStyle(Color.accentColor)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sectorCell(_ seconds: Double?) -> some View {
        Text(seconds.map { $0.formattedTime() } ?? "—")
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

// MARK: - Map

/// The satellite base map with the speed-colored racing line, sector markers, an
/// optional subdued comparison line, and a `MapProxy`-positioned replay dot.
///
/// Per spec §6.3 the replay dot is a SwiftUI `Circle` in an `.overlay` — NOT in the
/// `MapContent` builder — so per-frame head updates never re-diff the polylines
/// (the dominant, benchmark-invisible cost).
struct TrackMapView: View {
    let rendered: RenderedLap
    let comparison: RenderedLap?
    let replayPoint: (coordinate: CLLocationCoordinate2D, speed: Double, sector: Int)?
    let buckets: Int

    @State private var position: MapCameraPosition

    init(
        rendered: RenderedLap,
        comparison: RenderedLap?,
        replayPoint: (coordinate: CLLocationCoordinate2D, speed: Double, sector: Int)?,
        buckets: Int
    ) {
        self.rendered = rendered
        self.comparison = comparison
        self.replayPoint = replayPoint
        self.buckets = buckets
        _position = State(initialValue: .region(rendered.region))
    }

    /// Sector-boundary markers derived from the rendered runs' sector transitions:
    /// the first coordinate overall is S/F; the first run entering sector 1/2 marks the
    /// S1/S2 split line. (The VM does not publish gate lines, so markers are placed from
    /// the runs' `sector` field — fully grounded in the frozen contract.)
    private var sectorMarkers: [SectorMarker] {
        var markers: [SectorMarker] = []
        if let sf = rendered.runs.first?.coordinates.first {
            markers.append(SectorMarker(label: "S/F", coordinate: sf))
        }
        for sector in [1, 2] {
            if let run = rendered.runs.first(where: { $0.sector == sector }),
               let coord = run.coordinates.first {
                markers.append(SectorMarker(label: "S\(sector)", coordinate: coord))
            }
        }
        return markers
    }

    var body: some View {
        MapReader { proxy in
            Map(position: $position) {
                // Wide dark casing beneath the colored line for contrast on imagery.
                MapPolyline(coordinates: rendered.smoothed)
                    .stroke(.black.opacity(0.55), lineWidth: 8)

                // Subdued dashed comparison line (session best), visually subordinate.
                if let comparison {
                    MapPolyline(coordinates: comparison.smoothed)
                        .stroke(
                            .white.opacity(0.7),
                            style: StrokeStyle(lineWidth: 2, dash: [6, 5])
                        )
                }

                // Speed-colored RLE runs (tens of multi-vertex polylines, not hundreds).
                ForEach(Array(rendered.runs.enumerated()), id: \.offset) { _, run in
                    MapPolyline(coordinates: run.coordinates)
                        .stroke(
                            SpeedColorRamp.color(bucket: run.bucket, buckets: buckets),
                            lineWidth: 5
                        )
                }

                // Static sector-gate markers.
                ForEach(sectorMarkers) { marker in
                    Annotation(marker.label, coordinate: marker.coordinate) {
                        ZStack {
                            Circle().fill(.black).frame(width: 12, height: 12)
                            Circle().strokeBorder(.white, lineWidth: 2).frame(width: 12, height: 12)
                        }
                    }
                }
            }
            .mapStyle(.imagery)
            .overlay {
                // Replay dot — outside MapContent, repositioned each frame via MapProxy.
                if let replayPoint,
                   let pt = proxy.convert(replayPoint.coordinate, to: .local) {
                    Circle()
                        .fill(.white)
                        .frame(width: 16, height: 16)
                        .overlay(Circle().stroke(.black, lineWidth: 2))
                        .position(pt)
                        .allowsHitTesting(false)
                }
            }
            // Re-frame the camera when a different lap is rendered.
            .onChange(of: rendered.lapNumber) { _, _ in
                position = .region(rendered.region)
            }
        }
    }
}

private struct SectorMarker: Identifiable {
    let label: String
    let coordinate: CLLocationCoordinate2D
    var id: String { label }
}
