// VideoImporter.swift
// LapCoachAI (SP5) — copy an imported clip into Videos/ and estimate its sync offset from AVAsset
// metadata (not the filesystem date). Neutral offset when metadata is missing/ambiguous. Spec §5.4.

import Foundation
import AVFoundation

enum VideoImporter {
    struct Imported: Equatable {
        var relativePath: String
        var duration: Double
        var offset: Double
        var source: VideoSource
        var aligned: Bool
    }

    /// Copy `sourceURL` into Videos/<uuid>.mov and estimate the offset vs the session anchor.
    @MainActor
    static func importClip(from sourceURL: URL, sessionAnchorWallEpoch: Double?) async -> Imported? {
        let name = "\(UUID().uuidString).mov"
        let dest = VideoLibrary.videosDir().appendingPathComponent(name)
        do { try FileManager.default.copyItem(at: sourceURL, to: dest) } catch { return nil }

        let asset = AVURLAsset(url: dest)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        var offset = 0.0
        var source: VideoSource = .manualImport

        // Read the AVAsset creation-date metadata (not the filesystem date, which resets on copy).
        var created: Date?
        if let item = try? await asset.load(.creationDate) {
            created = (try? await item.load(.dateValue)) ?? nil
        }
        if let anchor = sessionAnchorWallEpoch, let created {
            offset = VideoSync.estimateOffset(anchorWallEpoch: anchor,
                                              videoCreationEpoch: created.timeIntervalSince1970)
            source = .timestampImport   // an estimate — still needs confirming via align
        }
        return Imported(relativePath: name, duration: duration, offset: offset, source: source, aligned: false)
    }
}
