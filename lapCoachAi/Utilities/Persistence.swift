// Persistence.swift
// LapCoachAI - SwiftData persistence configuration

import Foundation
import SwiftUI
import SwiftData

@MainActor
final class PersistenceController {
    static let shared = PersistenceController()

    let container: ModelContainer

    private init() {
        let schema = Schema([
            LapSession.self,
            LapData.self,
            TrackModel.self,
            TrackGate.self,
            CoachingSession.self,
            VideoClip.self
        ])

        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

        do {
            container = try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            // A migration failure or on-disk corruption must never become a crash loop.
            // Back up the existing store to a *.corrupt-backup so the user keeps a
            // recoverable copy, then retry once with a fresh store.
            print("ModelContainer init failed: \(error). Backing up store and recreating.")
            PersistenceController.backupStoreFiles(for: modelConfiguration)
            do {
                container = try ModelContainer(for: schema, configurations: [modelConfiguration])
            } catch {
                fatalError("Could not initialize ModelContainer after backup-and-recreate: \(error)")
            }
        }
    }

    /// Renames the on-disk SQLite store (and its -shm/-wal sidecars) to timestamped
    /// `.corrupt-backup` files so a fresh store can be created in their place.
    private static func backupStoreFiles(for configuration: ModelConfiguration) {
        let fileManager = FileManager.default
        let storeURL = configuration.url
        let timestamp = Int(Date().timeIntervalSince1970)

        for suffix in ["", "-shm", "-wal"] {
            let source = URL(fileURLWithPath: storeURL.path + suffix)
            guard fileManager.fileExists(atPath: source.path) else { continue }
            let backup = URL(fileURLWithPath: storeURL.path + suffix + ".corrupt-backup-\(timestamp)")
            do {
                if fileManager.fileExists(atPath: backup.path) {
                    try fileManager.removeItem(at: backup)
                }
                try fileManager.moveItem(at: source, to: backup)
                print("Backed up \(source.lastPathComponent) -> \(backup.lastPathComponent)")
            } catch {
                print("Failed to back up \(source.lastPathComponent): \(error)")
            }
        }
    }

    // MARK: - Preview Container with Sample Data

    static var preview: ModelContainer = {
        let schema = Schema([
            LapSession.self,
            LapData.self,
            TrackModel.self,
            TrackGate.self,
            CoachingSession.self,
            VideoClip.self
        ])

        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)

        do {
            let container = try ModelContainer(for: schema, configurations: [modelConfiguration])

            // Add sample data for previews
            let context = container.mainContext

            // Sample session 1
            let session1 = LapSession(
                trackName: "Speedway Circuit",
                date: Date().addingTimeInterval(-86400 * 2), // 2 days ago
                totalLaps: 3,
                bestLapTime: 45.32,
                userId: "preview_user"
            )

            let lap1 = LapData(lapNumber: 1, lapTime: 47.21, maxSpeed: 28.5, avgSpeed: 24.3)
            let lap2 = LapData(lapNumber: 2, lapTime: 45.32, maxSpeed: 30.2, avgSpeed: 25.8)
            let lap3 = LapData(lapNumber: 3, lapTime: 46.15, maxSpeed: 29.1, avgSpeed: 25.1)

            lap1.session = session1
            lap2.session = session1
            lap3.session = session1

            session1.lapData = [lap1, lap2, lap3]

            context.insert(session1)
            context.insert(lap1)
            context.insert(lap2)
            context.insert(lap3)

            // Sample session 2
            let session2 = LapSession(
                trackName: "Downtown Kart Track",
                date: Date().addingTimeInterval(-86400), // 1 day ago
                totalLaps: 5,
                bestLapTime: 52.18,
                userId: "preview_user"
            )

            let lap4 = LapData(lapNumber: 1, lapTime: 55.43, maxSpeed: 26.3, avgSpeed: 22.5)
            let lap5 = LapData(lapNumber: 2, lapTime: 53.21, maxSpeed: 27.8, avgSpeed: 23.2)
            let lap6 = LapData(lapNumber: 3, lapTime: 52.18, maxSpeed: 28.5, avgSpeed: 24.1)
            let lap7 = LapData(lapNumber: 4, lapTime: 53.87, maxSpeed: 27.2, avgSpeed: 23.5)
            let lap8 = LapData(lapNumber: 5, lapTime: 54.02, maxSpeed: 26.9, avgSpeed: 23.1)

            [lap4, lap5, lap6, lap7, lap8].forEach { $0.session = session2 }
            session2.lapData = [lap4, lap5, lap6, lap7, lap8]

            context.insert(session2)
            [lap4, lap5, lap6, lap7, lap8].forEach { context.insert($0) }

            return container
        } catch {
            fatalError("Could not create preview container: \(error)")
        }
    }()
}
