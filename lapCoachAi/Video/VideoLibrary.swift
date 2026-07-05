// VideoLibrary.swift
// LapCoachAI (SP5) — upsert one clip per session; copy-file storage under <AppSupport>/Videos/;
// replace deletes the previous file (no orphan). Spec §5.2.

import Foundation
import SwiftData

@MainActor
struct VideoLibrary {
    let context: ModelContext
    init(context: ModelContext) { self.context = context }

    static func videosDir() -> URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("Videos", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var v = URLResourceValues(); v.isExcludedFromBackup = true
            var d = dir; try? d.setResourceValues(v)
        }
        return dir
    }

    func clip(forSession sessionId: UUID) -> VideoClip? {
        let all = (try? context.fetch(FetchDescriptor<VideoClip>())) ?? []
        return all.first { $0.sessionId == sessionId }
    }

    func resolveURL(_ clip: VideoClip) -> URL? {
        let url = Self.videosDir().appendingPathComponent(clip.relativePath)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Upsert by sessionId; on replace, delete the previous copied file first (no orphan leak).
    func set(sessionId: UUID, relativePath: String, offsetSeconds: Double, durationSeconds: Double,
             source: VideoSource, aligned: Bool) {
        if let existing = clip(forSession: sessionId) {
            if existing.relativePath != relativePath {
                try? FileManager.default.removeItem(at: Self.videosDir().appendingPathComponent(existing.relativePath))
            }
            existing.relativePath = relativePath
            existing.offsetSeconds = offsetSeconds
            existing.durationSeconds = durationSeconds
            existing.sourceRaw = source.rawValue
            existing.aligned = aligned
        } else {
            context.insert(VideoClip(sessionId: sessionId, relativePath: relativePath, offsetSeconds: offsetSeconds,
                                     durationSeconds: durationSeconds, sourceRaw: source.rawValue, aligned: aligned))
        }
        try? context.save()
    }
}
