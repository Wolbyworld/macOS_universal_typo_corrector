import Foundation

enum PrivateServer {
    static let models = ["openai/gpt-oss-20b", "openai/gpt-oss-120b"]

    static func validHost(_ value: String) throws -> String {
        let host = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count == 4, labels[2] == "ts", labels[3] == "net",
              labels.prefix(2).allSatisfy({ label in
                (1...63).contains(label.count) && !label.hasPrefix("-") && !label.hasSuffix("-")
                && label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
              }) else { throw Failure.noServer }
        return host
    }

    enum Failure: LocalizedError {
        case noServer, wrongService, tooLong, unauthorized, limited, unavailable, incomplete

        var errorDescription: String? {
            switch self {
            case .noServer: return "Configure the private Tailscale server in Preferences."
            case .wrongService: return "Check the private Typo server. Your selection was not sent."
            case .tooLong: return "Select at most 8,000 characters and limit the prompt to 4,000 characters."
            case .unauthorized: return "This Mac is not enrolled. Check the device ID in Preferences."
            case .limited: return "The request or spending limit has been reached."
            case .unavailable: return "The private service is unavailable. Check Tailscale."
            case .incomplete: return "No complete correction was received. The original selection is unchanged."
            }
        }
    }

    struct Result: Decodable {
        let output_text: String
        let status: String
        let model: String
        let usage: Usage
        struct Usage: Decodable {
            let input_tokens: Int
            let output_tokens: Int
        }
    }

    static func request(host: String, token: String, model: String, prompt: String, text: String) throws -> URLRequest {
        let server = try validHost(host)
        guard models.contains(model), let url = URL(string: "https://\(server):10443/v1/responses")
        else { throw Failure.noServer }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.incomplete }
        guard text.unicodeScalars.count <= 8000, prompt.unicodeScalars.count <= 4000
        else { throw Failure.tooLong }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 55)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "input": text, "instructions": prompt, "max_output_tokens": 4000,
            "text": ["format": ["type": "text"]]
        ] as [String: Any])
        return req
    }

    // Check the exact route without a credential or selection. The marker detects a
    // routing mistake. TLS authenticates the host and the POST still requires enrollment.
    static func send(_ correction: URLRequest,
                     via transmit: (URLRequest) async throws -> (Data, URLResponse)) async throws -> (Data, URLResponse) {
        guard let url = correction.url else { throw Failure.noServer }
        var probe = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        probe.httpMethod = "HEAD"
        let (_, reply) = try await transmit(probe)
        guard let http = reply as? HTTPURLResponse, http.url == url, http.statusCode == 204,
              http.value(forHTTPHeaderField: "X-Luzia-Typo-Protocol") == "1"
        else { throw Failure.wrongService }
        try Task.checkCancellation()
        return try await transmit(correction)
    }

    static func correct(host: String, model: String, prompt: String, text: String) async throws -> Result {
        let host = try validHost(host)
        let req = try request(host: host, token: LocalKeys.token(host: host), model: model,
                              prompt: prompt, text: text)
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await send(req) { try await session.data(for: $0) }
        guard let http = response as? HTTPURLResponse, http.url == req.url else { throw Failure.unavailable }
        switch http.statusCode {
        case 200: break
        case 401, 403: throw Failure.unauthorized
        case 429: throw Failure.limited
        default: throw Failure.unavailable
        }
        guard let value = try? JSONDecoder().decode(Result.self, from: data),
              value.model == model, value.status == "completed",
              !value.output_text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw Failure.incomplete }
        return value
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
