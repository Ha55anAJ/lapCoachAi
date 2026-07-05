// VideoSync.swift
// LapCoachAI (SP5) — pure session↔video time mapping + the three offset estimators. Spec §5.1.

import Foundation

enum VideoSource: String, Codable, Equatable { case phone, timestampImport, manualImport }

enum VideoSync {
    /// videoTime = sessionTime + offset, or nil when outside [0, duration] ("no footage here").
    static func videoTime(sessionTime: Double, offset: Double, duration: Double) -> Double? {
        let v = sessionTime + offset
        return (v >= 0 && v <= duration) ? v : nil
    }
    static func sessionTime(videoTime: Double, offset: Double) -> Double { videoTime - offset }
    static func offsetFromCapture(firstFrameSessionTime: Double) -> Double { -firstFrameSessionTime }
    static func estimateOffset(anchorWallEpoch: Double, videoCreationEpoch: Double) -> Double {
        anchorWallEpoch - videoCreationEpoch
    }
    static func offsetFromAlignment(sessionTime: Double, videoTime: Double) -> Double { videoTime - sessionTime }
}
