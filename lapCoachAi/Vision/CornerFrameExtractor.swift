// CornerFrameExtractor.swift
// LapCoachAI (SP6) — pull a single downscaled JPEG frame from the session video at a given video time.
// AVFoundation-backed (device/simulator only); kept as a thin wrapper so the rest of the pipeline is
// pure and unit-testable. Downscales + compresses so the VLM payload stays small.

import Foundation
import AVFoundation
import UIKit

enum CornerFrameExtractor {
    /// A downscaled JPEG frame at `videoTime` seconds, or nil on failure.
    static func frameJPEG(url: URL, atVideoTime videoTime: Double,
                          maxDimension: CGFloat = 768, quality: CGFloat = 0.6) async -> Data? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxDimension, height: maxDimension)
        // A little tolerance keeps extraction fast; corner-frame precision doesn't need exact frames.
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.4, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.4, preferredTimescale: 600)

        let time = CMTime(seconds: max(0, videoTime), preferredTimescale: 600)
        do {
            let cgImage = try await generator.image(at: time).image
            return UIImage(cgImage: cgImage).jpegData(compressionQuality: quality)
        } catch {
            return nil
        }
    }
}
