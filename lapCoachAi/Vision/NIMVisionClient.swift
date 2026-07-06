// NIMVisionClient.swift
// LapCoachAI (SP6) — NVIDIA NIM vision (VLM) client. Same OpenAI-compatible endpoint and API key as
// the text NIMClient; the message carries one user turn with a text instruction + an inline base64
// image (data URI). Injectable URLSession so it's unit-testable via MockURLProtocol.

import Foundation

protocol VisionClient {
    func describe(imageJPEG: Data, prompt: String) async throws -> String
}

struct NvidiaNIMVisionClient: VisionClient {
    let config: NIMConfig
    let model: String
    let session: URLSession

    init(config: NIMConfig, model: String, session: URLSession = .shared) {
        self.config = config
        self.model = model
        self.session = session
    }

    func describe(imageJPEG: Data, prompt: String) async throws -> String {
        var req = URLRequest(url: URL(string: config.baseURL + "/chat/completions")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 25   // VLMs run slower than the text model
        req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let dataURI = "data:image/jpeg;base64," + imageJPEG.base64EncodedString()
        let content: [[String: Any]] = [
            ["type": "text", "text": prompt],
            ["type": "image_url", "image_url": ["url": dataURI]]
        ]
        let body: [String: Any] = [
            "model": model, "temperature": 0.2, "max_tokens": 220,
            "messages": [["role": "user", "content": content]]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw NIMError.badStatus((resp as? HTTPURLResponse)?.statusCode ?? -1)
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any],
              let text = msg["content"] as? String else { throw NIMError.decode }
        guard !text.isEmpty else { throw NIMError.noContent }
        return text
    }
}
