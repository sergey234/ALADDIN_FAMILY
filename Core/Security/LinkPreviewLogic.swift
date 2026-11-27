import Foundation

/// Free “where does this link go” answer. The page itself is never opened.
struct LinkPreviewSnapshot: Equatable, Decodable {
    let original: String
    let finalURL: String
    let host: String
    let homograph: Bool
    let redirects: Int

    enum CodingKeys: String, CodingKey {
        case original
        case finalURL = "final_url"
        case host
        case homograph
        case redirects
    }
}

enum LinkPreviewFailure: Error, Equatable {
    case empty
    case refused
    case rate
    case network
}

enum LinkQRPayload {
    /// http(s) address only. Family codes and plain text stay nil.
    static func httpURL(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 2000 else { return nil }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else { return nil }
        return trimmed
    }
}

enum LinkPreviewDecoding {
    static func snapshot(from data: Data) -> LinkPreviewSnapshot? {
        try? JSONDecoder().decode(LinkPreviewSnapshot.self, from: data)
    }

    static func failure(status: Int, body: Data) -> LinkPreviewFailure {
        let detail = detailCode(from: body)
        if status == 429 || detail == "rate_limit" {
            return .rate
        }
        if status == 400 {
            return .refused
        }
        return .network
    }

    private static func detailCode(from body: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            return ""
        }
        if let text = object["detail"] as? String {
            return text
        }
        if let nested = object["detail"] as? [String: Any], let error = nested["error"] as? String {
            return error
        }
        return ""
    }
}

protocol LinkPreviewTransport {
    func post(url: URL, body: Data) async throws -> (Int, Data)
}

struct URLSessionLinkPreviewTransport: LinkPreviewTransport {
    var session: URLSession = .shared

    func post(url: URL, body: Data) async throws -> (Int, Data) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 12
        request.httpBody = body
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (status, data)
    }
}

struct LinkPreviewService {
    var endpoint: URL
    var transport: LinkPreviewTransport

    static let path = "/api/public/link-preview"

    static func make(
        baseURL: String,
        path: String = LinkPreviewService.path,
        transport: LinkPreviewTransport = URLSessionLinkPreviewTransport()
    ) -> LinkPreviewService {
        let url = URL(string: baseURL + path)!
        return LinkPreviewService(endpoint: url, transport: transport)
    }

    func preview(_ raw: String) async -> Result<LinkPreviewSnapshot, LinkPreviewFailure> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return .failure(.empty)
        }
        guard LinkQRPayload.httpURL(from: trimmed) != nil else {
            return .failure(.refused)
        }
        let body: Data
        do {
            body = try JSONSerialization.data(withJSONObject: ["url": trimmed])
        } catch {
            return .failure(.network)
        }
        let status: Int
        let data: Data
        do {
            (status, data) = try await transport.post(url: endpoint, body: body)
        } catch {
            return .failure(.network)
        }
        if (200..<300).contains(status), let snapshot = LinkPreviewDecoding.snapshot(from: data) {
            return .success(snapshot)
        }
        return .failure(LinkPreviewDecoding.failure(status: status, body: data))
    }
}
