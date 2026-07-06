// VisionTests.swift
// LapCoachAI (SP6) — pure-logic tests for the Visual Read: prompt construction, VLM-output cleanup,
// and the NIM vision client's OpenAI-shape parsing / error path (dedicated mock protocol to avoid the
// shared-static race with NIMClientTests).

import Testing
import Foundation
@testable import lapCoachAi

// MARK: - VisionPromptBuilder

struct VisionPromptBuilderTests {
    @Test func embedsTurnSideSpeedAndNotes() {
        let ctx = CornerVisionContext(cornerIndex: 2, turnNumber: 3, side: "right",
                                      minSpeedKmh: 54, brakeNote: "slower than your best through here",
                                      lineNote: "grip still in hand")
        let p = VisionPromptBuilder.prompt(for: ctx)
        #expect(p.contains("Turn 3"))
        #expect(p.contains("right-hand"))
        #expect(p.contains("54 km/h"))
        #expect(p.contains("slower than your best through here"))
        #expect(p.contains("grip still in hand"))
        #expect(p.contains("Do NOT state"))   // the no-numbers grounding instruction
    }

    @Test func worksWithoutOptionalNotes() {
        let ctx = CornerVisionContext(cornerIndex: 0, turnNumber: 1, side: "left",
                                      minSpeedKmh: 40, brakeNote: nil, lineNote: nil)
        let p = VisionPromptBuilder.prompt(for: ctx)
        #expect(p.contains("Turn 1"))
        #expect(p.contains("left-hand"))
        #expect(p.contains("40 km/h"))
    }
}

// MARK: - VisionGate

struct VisionGateTests {
    @Test func stripsPreambleAndCapitalizes() {
        #expect(VisionGate.clean("  The image shows a kart on the kerb.  ") == "A kart on the kerb.")
    }

    @Test func collapsesNewlinesAndWhitespace() {
        #expect(VisionGate.clean("In the frame, wide entry.\n\nGood exit.") == "Wide entry. Good exit.")
    }

    @Test func leavesCleanTextAlone() {
        #expect(VisionGate.clean("Early apex, wide on exit.") == "Early apex, wide on exit.")
    }
}

// MARK: - NIM vision client (mocked transport)

final class MockVisionURLProtocol: URLProtocol {
    nonisolated(unsafe) static var responder: ((URLRequest) -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func startLoading() {
        let (code, data) = MockVisionURLProtocol.responder?(request) ?? (500, Data())
        let resp = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite(.serialized)
struct NIMVisionClientTests {
    private func mockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockVisionURLProtocol.self]
        return URLSession(configuration: cfg)
    }
    private let config = NIMConfig(baseURL: "https://x/v1", apiKey: "k", model: "m",
                                   visionModel: "meta/llama-3.2-11b-vision-instruct")

    @Test func parsesContentFromOpenAIShape() async throws {
        MockVisionURLProtocol.responder = { _ in
            (200, #"{"choices":[{"message":{"content":"Wide on entry, early apex."}}]}"#.data(using: .utf8)!)
        }
        let out = try await NvidiaNIMVisionClient(config: config, model: "vm", session: mockSession())
            .describe(imageJPEG: Data([0xFF, 0xD8, 0xFF]), prompt: "look")
        #expect(out == "Wide on entry, early apex.")
    }

    @Test func nonSuccessThrows() async {
        MockVisionURLProtocol.responder = { _ in (500, Data()) }
        await #expect(throws: (any Error).self) {
            _ = try await NvidiaNIMVisionClient(config: config, model: "vm", session: mockSession())
                .describe(imageJPEG: Data(), prompt: "look")
        }
    }
}
