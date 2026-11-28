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

/// What to do with the requests of the apps that match a base URL and a path: modify them before they
/// are sent, or answer them from this Mac without sending anything.
///
/// Bodies are not part of the rule: they live in JSON files, and the rule holds their paths.
struct MockRule: Hashable, Identifiable, Sendable {

    var id = UUID()
    var name = ""
    var isEnabled = true

    // Which requests: see `URLPattern`.
    /// `api.example.com`, `*.example.com`, `https://localhost:8080`…
    var baseURL = ""
    /// `/v1/home`. Empty: every path.
    var path = ""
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
    /// Read from, and saved to, the JSON file at `responseHeadersPath` when the rule has one.
    var responseHeaders: [HeaderField] = [HeaderField(name: "Content-Type", value: "application/json")]
    /// Path of the JSON file holding the headers of the mocked response (an object, a header per member),
    /// written like the paths of the bodies. Empty: the headers are written in the configuration file.
    var responseHeadersPath = ""
    /// Path of the JSON file holding the body of the mocked response. Empty: an empty body.
    var responseBodyPath = ""
    var delayMilliseconds = 0

    var urlPattern: URLPattern {
        URLPattern(baseURL: baseURL, path: path)
    }

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { return trimmed }
        let preview = urlPattern.preview
        return preview.isEmpty ? "New rule" : preview
    }

    /// A rule that neither modifies nor answers does nothing.
    var hasEffect: Bool { modifiesRequest || mocksResponse }

    var summary: String {
        var parts: [String] = []
        if mocksResponse { parts.append("answers \(statusCode)") }
        if modifiesRequest { parts.append("modifies the request") }
        let preview = urlPattern.preview
        let target = preview.isEmpty ? "nothing yet" : preview
        return ([method.isEmpty ? nil : method.uppercased(), target].compactMap { $0 } + (parts.isEmpty ? ["no effect"] : parts))
            .joined(separator: " · ")
    }

    // MARK: Matching

    func matches(url: String, method requestMethod: String) -> Bool {
        let wanted = method.trimmingCharacters(in: .whitespaces)
        if !wanted.isEmpty, wanted.caseInsensitiveCompare(requestMethod) != .orderedSame { return false }
        return urlPattern.matches(url)
    }

    /// The base URL and the path of the rules written before they were split: a match kind and a pattern.
    static func legacyTarget(match: String?, pattern: String) -> (baseURL: String, path: String) {
        let pattern = pattern.trimmingCharacters(in: .whitespaces)
        guard !pattern.isEmpty else { return ("", "") }
        switch match {
        case "urlContains":
            // Anywhere in the URL: the closest is anywhere in the path, on any host.
            return ("*", "**" + (pattern.hasPrefix("/") ? "" : "/") + pattern + "**")
        case "urlPrefix", "urlExact":
            guard let components = URLComponents(string: pattern.contains("://") ? pattern : "https://" + pattern),
                  let host = components.host else { return (pattern, "") }
            let scheme = pattern.contains("://") ? (components.scheme.map { "\($0)://" } ?? "") : ""
            let port = components.port.map { ":\($0)" } ?? ""
            return (scheme + host + port, components.path)
        default:
            // A domain used to cover its subdomains too.
            var host = pattern.lowercased()
            if let range = host.range(of: "://") { host = String(host[range.upperBound...]) }
            if let end = host.firstIndex(where: { $0 == "/" || $0 == "?" }) { host = String(host[..<end]) }
            return (host, "")
        }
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
        // The query is ignored: parameters often change from one call to the next (timestamps, pages).
        baseURL = (components?.host ?? "") + (components?.port.map { ":\($0)" } ?? "")
        path = components?.path ?? ""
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
