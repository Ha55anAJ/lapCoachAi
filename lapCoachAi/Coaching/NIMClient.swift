// NIMClient.swift
// LapCoachAI (SP4) — NVIDIA NIM (OpenAI-compatible) chat client. Injectable URLSession; short timeout so
// the template fallback kicks in promptly. Config loads from a GITIGNORED plist; absent → nil → no network.

import Foundation

struct NIMConfig: Equatable {
    var baseURL: String; var apiKey: String; var model: String; var visionModel: String? = nil
    static func load(bundle: Bundle = .main) -> NIMConfig? {
        guard let url = bundle.url(forResource: "NIMConfig", withExtension: "plist"),
              let d = try? Data(contentsOf: url),
              let p = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any],
              let base = p["baseURL"] as? String, let key = p["apiKey"] as? String, let model = p["model"] as? String,
              !key.isEmpty else { return nil }
        // Optional vision (VLM) model — absent/empty disables the per-corner Visual Read.
        let vision = (p["visionModel"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return NIMConfig(baseURL: base, apiKey: key, model: model, visionModel: vision)
    }
}

enum NIMError: Error { case badStatus(Int); case decode; case noContent }

protocol NIMClient { func complete(system: String, user: String) async throws -> String }

struct NvidiaNIMClient: NIMClient {
    let config: NIMConfig
    let session: URLSession
    init(config: NIMConfig, session: URLSession = .shared) { self.config = config; self.session = session }

    func complete(system: String, user: String) async throws -> String {
        var req = URLRequest(url: URL(string: config.baseURL + "/chat/completions")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["model": config.model, "temperature": 0.4, "max_tokens": 400,
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]]]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw NIMError.badStatus((resp as? HTTPURLResponse)?.statusCode ?? -1)
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any],
              let content = msg["content"] as? String else { throw NIMError.decode }
        guard !content.isEmpty else { throw NIMError.noContent }
        return content
    }
}
