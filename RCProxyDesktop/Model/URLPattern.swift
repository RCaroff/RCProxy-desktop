//
//  URLPattern.swift
//  RCProxy Desktop
//

import Foundation

/// The requests a rule applies to: a base URL and a path, both written by hand or picked among the
/// logged requests.
///
/// + The base URL is a host, with an optional scheme and port: `api.example.com`, `https://localhost:8080`.
///   `*` stands for any characters: `*.example.com` covers every environment (`api.example.com`, `api-qa.example.com`…),
///   `*` alone any host. Without a scheme, `http` and `https` both match.
/// + The path is matched as a whole: `/v1/home`. `*` stands for any characters but `/`
///   (one segment, or part of one), `**` for anything. An empty path matches every path.
/// + The query and the fragment are ignored.
struct URLPattern: Hashable, Sendable {

    /// Lowercased. `nil`: any scheme.
    let scheme: String?
    /// Lowercased, may hold `*`. Empty: the rule matches nothing.
    let host: String
    /// `nil`: any port.
    let port: Int?
    /// `""`: any path. Otherwise starts with `/`, without trailing `/` (but for the root).
    let path: String

    init(baseURL: String, path: String) {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        var scheme: String?
        if let range = base.range(of: "://") {
            let value = base[..<range.lowerBound].lowercased()
            scheme = value.isEmpty ? nil : value
            base = String(base[range.upperBound...])
        }
        base = Self.droppingQuery(base)
        // A base URL may end with the beginning of the path: `api.example.com/api`.
        var basePath = ""
        if let slash = base.firstIndex(of: "/") {
            basePath = String(base[slash...])
            base = String(base[..<slash])
        }
        var port: Int?
        if let colon = base.lastIndex(of: ":"), let number = Int(base[base.index(after: colon)...]) {
            port = number
            base = String(base[..<colon])
        }
        self.scheme = scheme
        self.host = base.lowercased()
        self.port = port
        self.path = Self.joined(basePath, path)
    }

    var isEmpty: Bool { host.isEmpty }

    // MARK: Matching

    func matches(_ url: String) -> Bool {
        guard !host.isEmpty, let components = URLComponents(string: url), let requestHost = components.host?.lowercased() else {
            return false
        }
        if let scheme, components.scheme?.lowercased() != scheme { return false }
        if let port, (components.port ?? Self.defaultPort(components.scheme)) != port { return false }
        guard Self.glob(host, requestHost) else { return false }
        guard !path.isEmpty else { return true }

        let requestPath = Self.normalized(components.path.isEmpty ? "/" : components.path)
        if Self.glob(path, requestPath) { return true }
        // `/v3/**` covers `/v3` too.
        if path.hasSuffix("/**") {
            let parent = String(path.dropLast(3))
            return Self.glob(parent.isEmpty ? "/" : parent, requestPath)
        }
        return false
    }

    /// `*` matches any characters but `/`, `**` any characters.
    static func glob(_ pattern: String, _ text: String) -> Bool {
        let p = Array(pattern), t = Array(text)
        var memo = [Int8](repeating: -1, count: (p.count + 1) * (t.count + 1))
        func match(_ i: Int, _ j: Int) -> Bool {
            let key = i * (t.count + 1) + j
            if memo[key] >= 0 { return memo[key] == 1 }
            let result: Bool
            if i == p.count {
                result = j == t.count
            } else if p[i] == "*" {
                let isDouble = i + 1 < p.count && p[i + 1] == "*"
                let next = isDouble ? i + 2 : i + 1
                result = match(next, j) || (j < t.count && (isDouble || t[j] != "/") && match(i, j + 1))
            } else {
                result = j < t.count && p[i] == t[j] && match(i + 1, j + 1)
            }
            memo[key] = result ? 1 : 0
            return result
        }
        return match(0, 0)
    }

    // MARK: Display

    /// What the rule mocks: `https://*.example.com/v1/home`, `api.example.com/**`.
    var preview: String {
        guard !host.isEmpty else { return "" }
        let scheme = scheme.map { "\($0)://" } ?? ""
        let port = port.map { ":\($0)" } ?? ""
        return scheme + host + port + (path.isEmpty ? "/**" : path)
    }

    /// The folders of the body files, after the URL: `["*.example.com", "v1", "home"]`.
    var folderComponents: [String] {
        let hostFolder = host.isEmpty ? "_" : host + (port.map { "_\($0)" } ?? "")
        let segments = path.split(separator: "/").map(String.init)
        return ([hostFolder] + segments).map(Self.folderName)
    }

    private static func folderName(_ name: String) -> String {
        var name = name.replacingOccurrences(of: ":", with: "_")
        if name == "." || name == ".." { name = "_" }
        return String(name.prefix(120))
    }

    // MARK: Helpers

    private static func droppingQuery(_ text: String) -> String {
        guard let end = text.firstIndex(where: { $0 == "?" || $0 == "#" }) else { return text }
        return String(text[..<end])
    }

    /// `/a/b/` → `/a/b`, `a` → `/a`. Empty stays empty: any path.
    static func normalized(_ path: String) -> String {
        let trimmed = droppingQuery(path.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !trimmed.isEmpty else { return "" }
        let segments = trimmed.split(separator: "/", omittingEmptySubsequences: true)
        return "/" + segments.joined(separator: "/")
    }

    private static func joined(_ basePath: String, _ path: String) -> String {
        let base = normalized(basePath), rest = normalized(path)
        // A base URL typed with a trailing `/` (`api.example.com/`) has no path of its own.
        if base.isEmpty || base == "/" { return rest }
        if rest.isEmpty || rest == "/" { return base }
        return base + rest
    }

    private static func defaultPort(_ scheme: String?) -> Int? {
        switch scheme?.lowercased() {
        case "http": return 80
        case "https": return 443
        default: return nil
        }
    }
}

/// What the logged requests offer to the editor of a rule.
enum LoggedURLs {

    struct Bases: Equatable {
        /// Hosts seen in the requests, the most used first: `api.example.com`, `localhost:8080`.
        var hosts: [String] = []
        /// The same, for every environment: `*.example.com`.
        var wildcards: [String] = []

        var isEmpty: Bool { hosts.isEmpty && wildcards.isEmpty }
    }

    static func bases(in urls: [String]) -> Bases {
        var counts: [String: Int] = [:]
        var wildcardCounts: [String: Int] = [:]
        for url in urls {
            guard let components = URLComponents(string: url), let host = components.host?.lowercased(), !host.isEmpty else { continue }
            let port = components.port.map { ":\($0)" } ?? ""
            counts[host + port, default: 0] += 1
            for wildcard in wildcards(of: host) {
                wildcardCounts[wildcard + port, default: 0] += 1
            }
        }
        func sorted(_ counts: [String: Int]) -> [String] {
            counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        }
        return Bases(hosts: sorted(counts), wildcards: sorted(wildcardCounts))
    }

    /// `api.qa.example.com` → `*.qa.example.com`, `*.example.com`. Nothing for `example.com`, `localhost` or an address.
    static func wildcards(of host: String) -> [String] {
        let labels = host.split(separator: ".").map(String.init)
        guard labels.count >= 3, !labels.allSatisfy({ Int($0) != nil }), !host.contains(":") else { return [] }
        return (1...(labels.count - 2)).map { "*." + labels[$0...].joined(separator: ".") }
    }

    /// The paths of the requests a base URL covers, sorted.
    static func paths(in urls: [String], base: String, limit: Int = 300) -> [String] {
        let pattern = URLPattern(baseURL: base, path: "")
        guard !pattern.isEmpty else { return [] }
        var paths = Set<String>()
        for url in urls where pattern.matches(url) {
            guard let path = URLComponents(string: url)?.path else { continue }
            paths.insert(URLPattern.normalized(path.isEmpty ? "/" : path))
        }
        return Array(paths.sorted().prefix(limit))
    }
}
