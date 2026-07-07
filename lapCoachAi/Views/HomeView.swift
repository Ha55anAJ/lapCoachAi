// HomeView.swift
// LapCoachAI - Home tab showing saved sessions and quick stats

import SwiftUI
import SwiftData
import Combine

struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var authViewModel: AuthViewModel
    @EnvironmentObject private var sessionViewModel: SessionViewModel

    @Query(sort: \LapSession.date, order: .reverse) private var sessions: [LapSession]

    private var bestOverallLapTime: String {
        let allLaps = sessions.flatMap { $0.lapData }
        guard let bestLap = allLaps.min(by: { $0.lapTime < $1.lapTime }) else {
            return "--:--"
        }
        return bestLap.formattedLapTime
    }

    var body: some View {
        ZStack {
            Theme.Palette.ink.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.lg) {
                    // Welcome Header — greeting + brand mark
                    HStack(alignment: .center, spacing: Theme.Space.md) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Welcome back")
                                .eyebrow()

                            (Text("LapCoach").foregroundStyle(Theme.Palette.text)
                             + Text("AI").foregroundStyle(Theme.Palette.accent))
                                .font(Theme.Typo.display(30, .heavy))

                            if let email = authViewModel.userEmail {
                                Text(email)
                                    .font(Theme.Typo.mono(11))
                                    .foregroundStyle(Theme.Palette.muted)
                            } else if authViewModel.isAnonymous {
                                Text("Guest User")
                                    .font(Theme.Typo.mono(11))
                                    .foregroundStyle(Theme.Palette.muted)
                            }
                        }

                        Spacer()

                        BrandMark(size: 46)
                    }
                    .padding(.top, Theme.Space.sm)

                    // Quick Stats
                    VStack(alignment: .leading, spacing: Theme.Space.sm) {
                        Text("Quick Stats")
                            .microlabel()

                        HStack(spacing: Theme.Space.md) {
                            StatCard(
                                title: "Sessions",
                                value: "\(sessions.count)",
                                icon: "timer",
                                color: Theme.Palette.text
                            )

                            StatCard(
                                title: "Best Lap",
                                value: bestOverallLapTime,
                                icon: "trophy.fill",
                                color: Theme.Palette.accent
                            )
                        }
                    }

                    // Recent Sessions Section
                    VStack(alignment: .leading, spacing: Theme.Space.sm) {
                        HStack {
                            Text("Recent Sessions")
                                .microlabel()

                            Spacer()

                            if !sessions.isEmpty {
                                NavigationLink {
                                    AllSessionsView()
                                } label: {
                                    HStack(spacing: 4) {
                                        Text("See All")
                                        Image(systemName: "chevron.right")
                                            .font(Theme.Typo.body(10, .bold))
                                    }
                                    .font(Theme.Typo.body(13, .semibold))
                                    .foregroundStyle(Theme.Palette.accent)
                                }
                            }
                        }

                        if sessions.isEmpty {
                            EmptyStateCard(
                                title: "No Sessions Yet",
                                message: "Start recording your first session in the Record tab"
                            )
                        } else {
                            VStack(spacing: Theme.Space.sm) {
                                ForEach(sessions.prefix(5)) { session in
                                    NavigationLink(destination: SessionDetailView(session: session)) {
                                        SessionRowView(session: session)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, Theme.Space.lg)
                .padding(.bottom, Theme.Space.xl)
            }
        }
        .navigationTitle("Home")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    // Only show Change Password for non-anonymous users
                    if !authViewModel.isAnonymous {
                        NavigationLink(destination: ChangePasswordView()) {
                            Label("Change Password", systemImage: "lock.rotation")
                        }

                        Divider()
                    }

                    Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                        Task {
                            await authViewModel.signOut()
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(Theme.Palette.text)
                }
            }
        }
    }
}

// MARK: - Session Row
struct SessionRowView: View {
    let session: LapSession

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.md) {
            VStack(alignment: .leading, spacing: 4) {
                Text(session.trackName)
                    .font(Theme.Typo.display(16, .bold))
                    .foregroundStyle(Theme.Palette.text)
                Text(session.date.formattedString())
                    .font(Theme.Typo.mono(10.5))
                    .foregroundStyle(Theme.Palette.muted)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                if session.bestLapTime > 0 {
                    Text(session.formattedBestLapTime)
                        .font(Theme.Typo.mono(15, .bold))
                        .foregroundStyle(Theme.Palette.accent)
                } else {
                    // No clean lap — show the mockup's "trace" status tag instead of a dashed time.
                    Pill(text: "TRACE")
                }
                Text("\(session.totalLaps) laps")
                    .font(Theme.Typo.mono(10.5))
                    .foregroundStyle(Theme.Palette.muted)
            }
        }
        .lcCard(padding: 13)
    }
}

// MARK: - Session Map Entry Gate
extension LapSession {
    /// True when the session is **finalized and has a telemetry trace**, i.e. the
    /// Session Map / analysis screen can be opened for it (spec §6.1, §9):
    /// `telemetryFileName != nil && state != "recording"`. An in-progress or
    /// recovering session over a partial trace is excluded.
    var canShowSessionMap: Bool {
        telemetryFileName != nil && state != "recording"
    }
}

// MARK: - Session Detail View
struct SessionDetailView: View {
    let session: LapSession
    @State private var exportURL: URL?

    /// Read the session's telemetry and write a GPX file to tmp; nil when no trace exists.
    private func makeGPX() -> URL? {
        guard let fileName = session.telemetryFileName else { return nil }
        let src = SessionStore.telemetryDirectory().appendingPathComponent(fileName)
        guard let reader = try? TelemetryReader(fileURL: src) else { return nil }
        let gpx = GPXBuilder.document(trackName: session.trackName,
                                      samples: reader.allGPS(),
                                      anchorWallEpoch: reader.header.anchorWallEpoch)
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(session.trackName)-\(session.date.formattedString()).gpx"
                .replacingOccurrences(of: "/", with: "-"))
        guard (try? gpx.write(to: dest, atomically: true, encoding: .utf8)) != nil else { return nil }
        return dest
    }

    var body: some View {
        ZStack {
            Theme.Palette.ink.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.lg) {
                    // Header — date eyebrow + track name
                    VStack(alignment: .leading, spacing: 6) {
                        Text(session.date.formattedString())
                            .microlabel()
                        Text(session.trackName)
                            .font(Theme.Typo.display(24, .heavy))
                            .foregroundStyle(Theme.Palette.text)
                    }

                    // Stat trio — best / laps / avg
                    HStack(spacing: Theme.Space.sm) {
                        DetailStatTile(
                            label: "Best",
                            value: session.formattedBestLapTime,
                            valueColor: Theme.Palette.accent
                        )
                        DetailStatTile(
                            label: "Laps",
                            value: "\(session.totalLaps)",
                            valueColor: Theme.Palette.text
                        )
                        DetailStatTile(
                            label: "Avg",
                            value: session.averageSpeed.formattedSpeedKmh(),
                            valueColor: Theme.Palette.text
                        )
                    }

                    // Prominent entry point to the SP2 Session Map — only for finalized
                    // sessions that have a telemetry trace (spec §6.1).
                    if session.canShowSessionMap {
                        NavigationLink(destination: SessionMapView(session: session)) {
                            Label("Open Session Map", systemImage: "map")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    }

                    // Summary — the numbers not carried by the stat trio
                    VStack(spacing: 0) {
                        InfoRow(label: "Total Time", value: session.formattedTotalTime)
                        if !session.lapData.isEmpty {
                            Rectangle()
                                .fill(Theme.Palette.hairline2)
                                .frame(height: 1)
                            let avgLapTime = session.totalTime / Double(session.totalLaps)
                            InfoRow(label: "Avg Lap Time", value: avgLapTime.formattedTime())
                        }
                    }
                    .lcCard(padding: 0)

                    // Per-lap table (best lap highlighted)
                    if !session.lapData.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.Space.sm) {
                            Text("Laps")
                                .microlabel()
                            LapsTable(session: session)
                        }
                    }
                }
                .padding(.horizontal, Theme.Space.lg)
                .padding(.vertical, Theme.Space.lg)
            }
        }
        .navigationTitle("Session Details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if session.telemetryFileName != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        exportURL = makeGPX()
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Export GPX")
                }
            }
        }
        .sheet(item: $exportURL) { url in
            ShareSheet(items: [url])
        }
    }
}

/// Identifiable URL so .sheet(item:) can present the share sheet directly off the export result.
extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}

/// UIActivityViewController wrapper for sharing files (GPX export).
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

// MARK: - All Sessions View
struct AllSessionsView: View {
    @Query(sort: \LapSession.date, order: .reverse) private var sessions: [LapSession]

    var body: some View {
        ZStack {
            Theme.Palette.ink.ignoresSafeArea()

            ScrollView {
                if sessions.isEmpty {
                    EmptyStateCard(
                        title: "No Sessions Yet",
                        message: "Start recording your first session in the Record tab"
                    )
                    .padding(.top, Theme.Space.xl)
                } else {
                    VStack(spacing: Theme.Space.sm) {
                        ForEach(sessions) { session in
                            NavigationLink(destination: SessionDetailView(session: session)) {
                                SessionRowView(session: session)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, Theme.Space.md)
                }
            }
            .padding(.horizontal, Theme.Space.lg)
        }
        .navigationTitle("All Sessions")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Detail building blocks

/// One tile of the session-detail stat trio (best / laps / avg).
private struct DetailStatTile: View {
    let label: String
    let value: String
    let valueColor: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .microlabel()
            Text(value)
                .font(Theme.Typo.mono(17, .bold))
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lcCard(padding: 11)
    }
}

/// A label/value row for the detail summary card.
private struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .font(Theme.Typo.body(13))
                .foregroundStyle(Theme.Palette.muted)
            Spacer()
            Text(value)
                .font(Theme.Typo.mono(13, .semibold))
                .foregroundStyle(Theme.Palette.text)
        }
        .padding(.horizontal, Theme.Space.md)
        .padding(.vertical, 12)
    }
}

/// Mono per-lap table with hairline rules; the best lap's time is drawn in accent.
private struct LapsTable: View {
    let session: LapSession

    var body: some View {
        let laps = session.lapData.sorted(by: { $0.lapNumber < $1.lapNumber })
        VStack(spacing: 0) {
            HStack {
                Text("LAP")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("TIME")
                    .frame(width: 78, alignment: .trailing)
                Text("SPEED")
                    .frame(width: 82, alignment: .trailing)
            }
            .microlabel()
            .padding(.horizontal, Theme.Space.md)
            .padding(.vertical, 9)

            ForEach(laps) { lap in
                Rectangle()
                    .fill(Theme.Palette.hairline2)
                    .frame(height: 1)

                let isBest = lap.lapTime == session.bestLapTime
                HStack {
                    Text("\(lap.lapNumber)")
                        .font(Theme.Typo.mono(12, .semibold))
                        .foregroundStyle(Theme.Palette.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(lap.formattedLapTime)
                        .font(Theme.Typo.mono(12, isBest ? .bold : .semibold))
                        .foregroundStyle(isBest ? Theme.Palette.accent : Theme.Palette.text)
                        .frame(width: 78, alignment: .trailing)
                    Text(lap.avgSpeed.formattedSpeedKmh())
                        .font(Theme.Typo.mono(12))
                        .foregroundStyle(Theme.Palette.muted)
                        .frame(width: 82, alignment: .trailing)
                }
                .padding(.horizontal, Theme.Space.md)
                .padding(.vertical, 9)
            }
        }
        .lcCard(padding: 0)
    }
}

/// Themed empty state for the sessions lists.
private struct EmptyStateCard: View {
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: Theme.Space.sm) {
            Text("🏁")
                .font(.system(size: 30))
            Text(title)
                .font(Theme.Typo.display(16, .bold))
                .foregroundStyle(Theme.Palette.text)
            Text(message)
                .font(Theme.Typo.body(13))
                .foregroundStyle(Theme.Palette.muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Space.xl)
        .lcCard()
    }
}
//
//#Preview {
//    NavigationStack {
//        HomeView()
//    }
//    .environmentObject(AuthViewModel())
//    .environmentObject(SessionViewModel())
//    .modelContainer(for: [LapSession.self, LapData.self], inMemory: true)
//}
