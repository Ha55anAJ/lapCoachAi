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
    @StateObject private var visionVM = VisionViewModel(analyzer: VisionAnalyzer.make())

    init(session: LapSession, container: ModelContainer) {
        self.session = session
        self.container = container
        _viewModel = StateObject(
            wrappedValue: SessionAnalysisViewModel(session: session, container: container)
        )
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.Palette.ink)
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
            VStack(spacing: Theme.Space.md) {
                lapHeader

                // Elevated hero: satellite line with a speed legend + hairline frame.
                TrackMapView(
                    rendered: rendered,
                    comparison: viewModel.comparisonRendered,
                    replayPoint: replay.current,
                    buckets: 7
                )
                .frame(minHeight: 320)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .overlay(alignment: .bottomLeading) { speedLegend }
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .strokeBorder(Theme.Palette.hairline, lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.3), radius: 16, y: 8)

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
                        HStack(spacing: Theme.Space.sm) {
                            Image(systemName: "brain.head.profile")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(Theme.Palette.accent)
                            Text("Coaching")
                                .font(Theme.Typo.display(15, .semibold))
                                .foregroundStyle(Theme.Palette.text)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Theme.Palette.accent)
                        }
                        .lcCard()
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(Theme.Palette.accent)
                                .frame(width: 3)
                                .padding(.vertical, 10)
                        }
                    }
                    .buttonStyle(.plain)

                    videoSection

                    cornerVisionSection
                }
            }
            .padding(Theme.Space.md)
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

    /// Speed-ramp key, pinned bottom-left over the imagery (dark chip → white text is correct here).
    private var speedLegend: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Theme.Gradients.speed)
                .frame(width: 22, height: 5)
            Text("SLOW → FAST")
                .font(Theme.Typo.body(8.5, .bold))
                .tracking(1)
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.black.opacity(0.5), in: Capsule())
        .padding(Theme.Space.sm)
    }

    /// SP6 Visual Read — per-corner VLM analysis of the onboard frame. Only when a synced clip exists
    /// AND a vision model is configured (VisionAnalyzer.make() non-nil).
    @ViewBuilder private var cornerVisionSection: some View {
        let _ = videoReloadToken
        let lib = VideoLibrary(context: container.mainContext)
        if visionVM.isAvailable,
           let clip = lib.clip(forSession: session.id), let url = lib.resolveURL(clip) {
            CornerVisionSection(viewModel: viewModel, visionVM: visionVM,
                                videoURL: url, offset: clip.offsetSeconds, duration: clip.durationSeconds)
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
                HStack(spacing: Theme.Space.sm) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(clip.aligned ? Theme.Palette.accent : Theme.Palette.warn)
                    Text(clip.aligned ? "Re-align video" : "Align video — not synced yet")
                        .font(Theme.Typo.body(13, .semibold))
                        .foregroundStyle(clip.aligned ? Theme.Palette.text : Theme.Palette.warn)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.Palette.muted)
                }
                .lcCard()
            }
            .buttonStyle(.plain)
        } else {
            Button { showImporter = true } label: {
                HStack(spacing: Theme.Space.sm) {
                    Image(systemName: "video.badge.plus")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.Palette.accent)
                    Text("Add video")
                        .font(Theme.Typo.display(15, .semibold))
                        .foregroundStyle(Theme.Palette.text)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.Palette.accent)
                }
                .lcCard()
            }
            .buttonStyle(.plain)
        }
    }

    /// Top header: the lap selector styled as a neutral menu pill, trailing.
    private var lapHeader: some View {
        HStack {
            Spacer()
            lapPicker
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
        .tint(Theme.Palette.text)
        .font(Theme.Typo.mono(12, .bold))
        .padding(.horizontal, Theme.Space.sm)
        .padding(.vertical, Theme.Space.xs)
        .background(Theme.Palette.elevated, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                .strokeBorder(Theme.Palette.hairline, lineWidth: 1)
        )
    }

    // MARK: HUD readout strip

    private var readout: some View {
        let point = replay.current
        return HStack(spacing: 0) {
            hudMetric(
                label: "SPEED",
                value: ReplayReadout.speedText(metersPerSecond: point?.speed ?? -1),
                tint: Theme.Palette.live
            )
            hudDivider
            hudMetric(
                label: "SECTOR",
                value: point.map { ReplayReadout.sectorText($0.sector) } ?? "—",
                tint: Theme.Palette.text
            )
            if let compLap = viewModel.comparisonLapNumber {
                hudDivider
                hudMetric(label: "VS LAP", value: "\(compLap)", tint: Theme.Palette.muted)
            }
        }
        .lcCard(padding: Theme.Space.md)
    }

    private func hudMetric(label: String, value: String, tint: Color) -> some View {
        VStack(spacing: 4) {
            Text(label).microlabel()
            Text(value)
                .font(Theme.Typo.mono(20, .bold))
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity)
    }

    private var hudDivider: some View {
        Rectangle()
            .fill(Theme.Palette.hairline)
            .frame(width: 1, height: 30)
    }

    // MARK: Transport control bar

    private func transportControls(_ rendered: RenderedLap) -> some View {
        // Defensive: an analyzable lap always has lapStart < lapEnd, but keep the
        // Slider range non-empty regardless.
        let upper = max(rendered.lapEnd, rendered.lapStart + 0.001)
        return VStack(spacing: Theme.Space.sm) {
            Slider(
                value: Binding(get: { replay.t }, set: { replay.seek(to: $0) }),
                in: rendered.lapStart...upper
            )
            .tint(Theme.Palette.accent)

            HStack(spacing: Theme.Space.md) {
                // Solid papaya transport disc — the single action accent in the control bar.
                Button {
                    replay.isPlaying ? replay.pause() : replay.play()
                } label: {
                    Image(systemName: replay.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .black))
                        .foregroundStyle(Theme.Palette.accentInk)
                        .frame(width: 46, height: 46)
                        .background(Theme.Gradients.accentButton, in: Circle())
                        .shadow(color: Theme.Palette.accent.opacity(0.45), radius: 10, y: 4)
                }

                // 1× / 2× rate chip — outlined in accent while boosted, neutral at 1×.
                Button {
                    replay.rate = (replay.rate == 1 ? 2 : 1)   // 1× / 2× only
                } label: {
                    Text(replay.rate == 1 ? "1×" : "2×")
                        .font(Theme.Typo.mono(15, .bold))
                        .foregroundStyle(replay.rate == 1 ? Theme.Palette.muted : Theme.Palette.accent)
                        .frame(width: 46, height: 34)
                        .background(
                            Theme.Palette.elevated,
                            in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                                .strokeBorder(
                                    replay.rate == 1 ? Theme.Palette.hairline : Theme.Palette.accent.opacity(0.5),
                                    lineWidth: 1
                                )
                        )
                }

                Spacer()

                Text(replay.t.formattedTime())
                    .font(Theme.Typo.mono(15))
                    .foregroundStyle(Theme.Palette.muted)
            }
        }
        .lcCard()
    }

    // MARK: Sector-time table (SP2's quantitative lap-vs-lap comparison)

    private var sectorTable: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text("SECTOR TIMES").microlabel()

            HStack {
                Text("LAP").frame(width: 56, alignment: .leading)
                Text("S1").frame(maxWidth: .infinity, alignment: .trailing)
                Text("S2").frame(maxWidth: .infinity, alignment: .trailing)
                Text("S3").frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(Theme.Typo.body(9, .bold))
            .tracking(1)
            .foregroundStyle(Theme.Palette.muted)

            ForEach(viewModel.sectorTable, id: \.lap) { row in
                VStack(spacing: Theme.Space.xs) {
                    HStack {
                        Text("Lap \(row.lap)")
                            .frame(width: 56, alignment: .leading)
                            .foregroundStyle(Theme.Palette.muted)
                        sectorCell(row.times.s1)
                        sectorCell(row.times.s2)
                        sectorCell(row.times.s3)
                    }
                    .font(Theme.Typo.mono(12))
                    .foregroundStyle(Theme.Palette.text)
                    Divider().overlay(Theme.Palette.hairline2)
                }
            }
            if let ideal = viewModel.idealLap {
                HStack {
                    Text("Ideal").frame(width: 56, alignment: .leading)
                    sectorCell(ideal.s1)
                    sectorCell(ideal.s2)
                    sectorCell(ideal.s3)
                }
                .font(Theme.Typo.mono(12, .bold))
                .foregroundStyle(Theme.Palette.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lcCard()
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

    @State private var is3D = false
    @State private var lastFollowed: CLLocationCoordinate2D?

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
                    .stroke(.black.opacity(0.55), lineWidth: 9)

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
                            lineWidth: 6
                        )
                }

                // Static sector-gate markers: S/F is a solid disc, splits are hollow rings.
                ForEach(sectorMarkers) { marker in
                    Annotation(marker.label, coordinate: marker.coordinate) {
                        ZStack {
                            Circle()
                                .fill(marker.label == "S/F" ? Color.white : Color.black.opacity(0.65))
                                .frame(width: 12, height: 12)
                            Circle()
                                .strokeBorder(marker.label == "S/F" ? Color.black : Color.white, lineWidth: 2)
                                .frame(width: 12, height: 12)
                        }
                    }
                }
            }
            .mapStyle(is3D ? .imagery(elevation: .realistic) : .imagery)
            .overlay {
                // Replay dot — outside MapContent, repositioned each frame via MapProxy.
                // Papaya ring marks "you" on your line; white core keeps it legible on imagery.
                if let replayPoint,
                   let pt = proxy.convert(replayPoint.coordinate, to: .local) {
                    Circle()
                        .fill(.white)
                        .frame(width: 15, height: 15)
                        .overlay(Circle().strokeBorder(Theme.Palette.accent, lineWidth: 3))
                        .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
                        .position(pt)
                        .allowsHitTesting(false)
                }
            }
            // 3D flyover toggle — pitched chase camera that follows the replay head.
            .overlay(alignment: .topTrailing) {
                Button {
                    is3D.toggle()
                    if is3D {
                        let center = replayPoint?.coordinate ?? rendered.region.center
                        withAnimation(.easeInOut(duration: 0.8)) {
                            position = .camera(MapCamera(centerCoordinate: center,
                                                         distance: 650, heading: 0, pitch: 62))
                        }
                    } else {
                        withAnimation(.easeInOut(duration: 0.6)) { position = .region(rendered.region) }
                    }
                } label: {
                    Text(is3D ? "2D" : "3D")
                        .font(Theme.Typo.mono(12, .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11).padding(.vertical, 7)
                        .background(.black.opacity(0.55), in: Capsule())
                }
                .padding(Theme.Space.sm)
            }
            // Chase-follow while replaying in 3D (bearing = direction of travel, ~2 m dead-band).
            .onChange(of: replayKey) { _, _ in
                guard is3D, let coord = replayPoint?.coordinate else { return }
                if let last = lastFollowed {
                    let moved = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
                        .distance(from: CLLocation(latitude: last.latitude, longitude: last.longitude))
                    guard moved > 2 else { return }
                    let heading = Self.bearing(from: last, to: coord)
                    withAnimation(.linear(duration: 0.35)) {
                        position = .camera(MapCamera(centerCoordinate: coord,
                                                     distance: 380, heading: heading, pitch: 65))
                    }
                }
                lastFollowed = coord
            }
            // Re-frame the camera when a different lap is rendered.
            .onChange(of: rendered.lapNumber) { _, _ in
                is3D = false
                position = .region(rendered.region)
            }
        }
    }

    /// Stable change key for the replay coordinate (CLLocationCoordinate2D is not Equatable).
    private var replayKey: String {
        replayPoint.map { "\($0.coordinate.latitude),\($0.coordinate.longitude)" } ?? ""
    }

    /// Initial bearing (degrees 0..<360) from one coordinate to another.
    private static func bearing(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let deg = atan2(y, x) * 180 / .pi
        return deg < 0 ? deg + 360 : deg
    }
}

private struct SectorMarker: Identifiable {
    let label: String
    let coordinate: CLLocationCoordinate2D
    var id: String { label }
}
