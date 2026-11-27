//
//  MockRule.swift
//  RCProxy Desktop
//

import Foundation
import Observation
import RCProxyCore

/// A header being edited: unlike a dictionary, it keeps its position and may be incomplete.
struct HeaderField: Hashable, Identifiable, Sendable {
    var id = UUID()
    var name = ""
    var value = ""

    init(name: String = "", value: String = "") {
        self.name = name
        self.value = value
    }

    static func fields(from headers: [String: String]) -> [HeaderField] {
        headers.sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { HeaderField(name: $0.key, value: $0.value) }
    }
}

extension [HeaderField] {
    /// The complete headers. Names are trimmed; fields without a name are left out.
    var dictionary: [String: String] {
        var headers: [String: String] = [:]
        for field in self {
            let name = field.name.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { headers[name] = field.value }
        }
        return headers
    }
}

/// What to do with the requests of the apps that match a URL or a domain: modify them before they
/// are sent, or answer them from this Mac without sending anything.
///
/// Bodies are not part of the rule: they live in JSON files, and the rule holds their paths.
struct MockRule: Hashable, Identifiable, Sendable {

    enum MatchKind: String, CaseIterable, Identifiable, Sendable {
        case domain, urlPrefix, urlContains, urlExact

        var id: String { rawValue }

        var title: String {
            switch self {
            case .domain: return "Domain"
            case .urlPrefix: return "URL starts with"
            case .urlContains: return "URL contains"
            case .urlExact: return "URL is"
            }
        }

        var placeholder: String {
            switch self {
            case .domain: return "api.example.com"
            case .urlPrefix: return "https://api.example.com/v3/users"
            case .urlContains: return "/v3/users"
            case .urlExact: return "https://api.example.com/v3/users?page=1"
            }
        }
    }

    var id = UUID()
    var name = ""
    var isEnabled = true

    // Which requests.
    var matchKind: MatchKind = .domain
    var pattern = ""
    /// Empty: any method.
    var method = ""

    // Request.
    var modifiesRequest = false
    /// Replaces the whole URL. Empty: unchanged.
    var requestURL = ""
    /// Replaces the scheme, host and port only (`staging.example.com`, `http://localhost:8080`). Empty: unchanged.
    var requestHost = ""
    /// Headers to set. A header with an empty value is removed from the request.
    var requestHeaders: [HeaderField] = []
    var replacesRequestBody = false
    /// Path of the JSON file holding the body sent instead of the one of the app, as written in the
    /// configuration file: relative to it, absolute, or starting with `~`. Empty: an empty body.
    var requestBodyPath = ""

    // Response.
    var mocksResponse = false
    var statusCode = 200
    var responseHeaders: [HeaderField] = [HeaderField(name: "Content-Type", value: "application/json")]
    /// Path of the JSON file holding the body of the mocked response. Empty: an empty body.
    var responseBodyPath = ""
    var delayMilliseconds = 0

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { return trimmed }
        return pattern.isEmpty ? "New rule" : pattern
    }

    /// A rule that neither modifies nor answers does nothing.
    var hasEffect: Bool { modifiesRequest || mocksResponse }

    var summary: String {
        var parts: [String] = []
        if mocksResponse { parts.append("answers \(statusCode)") }
        if modifiesRequest { parts.append("modifies the request") }
        let target = pattern.isEmpty ? "nothing yet" : "\(matchKind.title.lowercased()) \(pattern)"
        return ([method.isEmpty ? nil : method.uppercased(), target].compactMap { $0 } + (parts.isEmpty ? ["no effect"] : parts))
            .joined(separator: " · ")
    }

    // MARK: Matching

    func matches(url: String, method requestMethod: String) -> Bool {
        let pattern = pattern.trimmingCharacters(in: .whitespaces)
        guard !pattern.isEmpty else { return false }
        let wanted = method.trimmingCharacters(in: .whitespaces)
        if !wanted.isEmpty, wanted.caseInsensitiveCompare(requestMethod) != .orderedSame { return false }

        switch matchKind {
        case .domain:
            guard let host = URLComponents(string: url)?.host?.lowercased() else { return false }
            let domain = Self.host(in: pattern)
            return !domain.isEmpty && (host == domain || host.hasSuffix("." + domain))
        case .urlPrefix:
            return url.lowercased().hasPrefix(pattern.lowercased())
        case .urlContains:
            return url.lowercased().contains(pattern.lowercased())
        case .urlExact:
            return url == pattern
        }
    }

    /// `https://API.example.com:443/path` → `api.example.com`
    private static func host(in pattern: String) -> String {
        var host = pattern.lowercased()
        if let range = host.range(of: "://") { host = String(host[range.upperBound...]) }
        if let end = host.firstIndex(where: { $0 == "/" || $0 == ":" || $0 == "?" }) { host = String(host[..<end]) }
        return host.hasPrefix("*.") ? String(host.dropFirst(2)) : host
    }

    // MARK: Effects

    /// The request as this rule wants it sent.
    /// - parameter replacementBody: The content of the request body file, when the rule replaces the body.
    ///   `nil` keeps the body of the app.
    func applied(to request: RemoteExecutionRequest, replacementBody: Data? = nil) -> RemoteExecutionRequest {
        guard modifiesRequest else { return request }
        var request = request

        let url = requestURL.trimmingCharacters(in: .whitespaces)
        let host = requestHost.trimmingCharacters(in: .whitespaces)
        if !url.isEmpty {
            request.url = url
        } else if !host.isEmpty, var components = URLComponents(string: request.url),
                  let target = URLComponents(string: host.contains("://") ? host : "//" + host), let targetHost = target.host {
            if let scheme = target.scheme { components.scheme = scheme }
            components.host = targetHost
            components.port = target.port
            if let rewritten = components.string { request.url = rewritten }
        }

        for field in requestHeaders {
            let name = field.name.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            for existing in request.headers.keys where existing.caseInsensitiveCompare(name) == .orderedSame {
                request.headers[existing] = nil
            }
            if !field.value.isEmpty {
                request.headers[name] = field.value
            }
        }

        if replacesRequestBody, let replacementBody {
            request.body = replacementBody
        }
        return request
    }

    /// The response this rule answers with. `body` is the content of its body file.
    func mockedResult(id: String, body: Data) -> RemoteExecutionResult {
        RemoteExecutionResult(
            id: id,
            statusCode: statusCode,
            headers: responseHeaders.dictionary,
            body: body
        )
    }

    /// A mock answering what a request received, ready to be adjusted. The body is written to a file
    /// by the store, which then sets `responseBodyPath`.
    init(mocking item: RequestItem) {
        let components = URLComponents(string: item.fullURL)
        // Query parameters often change from one call to the next (timestamps, pages): match the path.
        var base = components
        base?.query = nil
        base?.fragment = nil
        matchKind = .urlPrefix
        pattern = base?.string ?? item.fullURL
        method = item.method
        name = "\(item.method) \(components?.path ?? item.fullURL)"
        mocksResponse = true
        statusCode = item.statusCode == 0 ? 200 : item.statusCode
        // The body is stored decoded and its length will change: these would lie.
        let dropped = ["content-encoding", "content-length", "transfer-encoding"]
        let headers = item.responseHeaders.filter { !dropped.contains($0.key.lowercased()) }
        responseHeaders = headers.isEmpty ? [HeaderField(name: "Content-Type", value: "application/json")] : HeaderField.fields(from: headers)
    }

    init() {}
}
