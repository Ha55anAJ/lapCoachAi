// NIMClientTests.swift
// LapCoachAI (SP4) — NVIDIA NIM client parsing + error, via a mocked URLProtocol (spec §5.3).

import Testing
import Foundation
@testable import lapCoachAi

final class MockURLProtocol: URLProtocol {
    nonisolated(unsafe) static var responder: ((URLRequest) -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func startLoading() {
        let (code, data) = MockURLProtocol.responder?(request) ?? (500, Data())
        let resp = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite(.serialized)   // tests share MockURLProtocol.responder (a static) — must not run in parallel
struct NIMClientTests {
    private func mockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: cfg)
    }
    private let config = NIMConfig(baseURL: "https://x/v1", apiKey: "k", model: "m")

    @Test func parsesContentFromOpenAIShape() async throws {
        MockURLProtocol.responder = { _ in
            (200, #"{"choices":[{"message":{"content":"hello coach"}}]}"#.data(using: .utf8)!)
        }
        let out = try await NvidiaNIMClient(config: config, session: mockSession())
            .complete(system: "s", user: "u")
        #expect(out == "hello coach")
    }
    @Test func nonSuccessThrows() async {
        MockURLProtocol.responder = { _ in (503, Data()) }
        await #expect(throws: (any Error).self) {
            _ = try await NvidiaNIMClient(config: config, session: mockSession()).complete(system: "s", user: "u")
        }
    }
}
