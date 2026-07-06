// VisionAnalyzer.swift
// LapCoachAI (SP6) — orchestrates one corner's Visual Read: corner station → video time (VideoSync) →
// frame (CornerFrameExtractor) → VLM (VisionClient) → cleaned observation (VisionGate). MainActor,
// because it drives on-demand UI work; the network + frame work is awaited off the main thread.

import Foundation

enum VisionUnavailable: Error, Equatable { case noFootage, noFrame, network }

@MainActor
final class VisionAnalyzer {
    private let client: VisionClient
    init(client: VisionClient) { self.client = client }

    func analyze(videoURL: URL, offset: Double, duration: Double,
                 sessionTimeAtCorner: Double,
                 context: CornerVisionContext) async -> Result<VisionObservation, VisionUnavailable> {
        guard let videoTime = VideoSync.videoTime(sessionTime: sessionTimeAtCorner,
                                                  offset: offset, duration: duration) else {
            return .failure(.noFootage)
        }
        guard let jpeg = await CornerFrameExtractor.frameJPEG(url: videoURL, atVideoTime: videoTime) else {
            return .failure(.noFrame)
        }
        do {
            let raw = try await client.describe(imageJPEG: jpeg, prompt: VisionPromptBuilder.prompt(for: context))
            return .success(VisionObservation(cornerIndex: context.cornerIndex, text: VisionGate.clean(raw)))
        } catch {
            return .failure(.network)
        }
    }

    /// Build from the bundled NIM config; nil when no `visionModel` is configured (Visual Read hidden).
    static func make(bundle: Bundle = .main) -> VisionAnalyzer? {
        guard let cfg = NIMConfig.load(bundle: bundle), let visionModel = cfg.visionModel else { return nil }
        return VisionAnalyzer(client: NvidiaNIMVisionClient(config: cfg, model: visionModel))
    }
}
