//
//  Execution.swift
//  RCProxy Desktop
//
//  The requests the connected apps hand over to this Mac: performed for real, modified, or mocked.
//

import Foundation
import RCProxyCore

/// Why a request in the list is not exactly what the app sent and received.
enum RecordNote: Sendable, Equatable {
    /// Sent from this Mac with "Edit and Resend": the app never saw it.
    case replay
    /// Answered by a mock, without any network access. `problem` tells what went wrong with its body file.
    case mocked(rule: String, problem: String? = nil)
    /// Modified by a rule before being sent. `sentTo` is set when the URL was changed.
    case modified(rule: String, sentTo: String?, problem: String? = nil)

    var symbolName: String {
        switch self {
        case .replay: return "arrow.clockwise"
        case .mocked: return "theatermasks.fill"
        case .modified: return "pencil"
        }
    }

    var shortTitle: String {
        switch self {
        case .replay: return "Resent"
        case .mocked: return "Mocked"
        case .modified: return "Modified"
        }
    }

    var explanation: String {
        switch self {
        case .replay:
            return "Sent from this Mac. The app did not make this request and did not receive its response."
        case .mocked(let rule, let problem):
            return "Answered by the mock “\(rule)”: no request was sent to the server." + (problem.map { " \($0)" } ?? "")
        case .modified(let rule, let sentTo, let problem):
            let suffix = problem.map { " \($0)" } ?? ""
            if let sentTo {
                return "Modified by “\(rule)” before being sent to \(sentTo)." + suffix
            }
            return "Modified by “\(rule)” before being sent. The headers and body shown here are those of the app." + suffix
        }
    }
}

/// Performs HTTP requests from this Mac, on behalf of an app.
struct HTTPExecutor: Sendable {

    private let session: URLSession

    init() {
        // Cookies, caches and credentials belong to the app: everything it wants sent is in the request.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCredentialStorage = nil
        session = URLSession(configuration: configuration)
    }

    func perform(_ request: RemoteExecutionRequest) async -> RemoteExecutionResult {
        guard let url = URL(string: request.url), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host != nil else {
            return .failure(id: request.id, URLError(.badURL))
        }
        var urlRequest = URLRequest(url: url, timeoutInterval: max(1, request.timeout))
        urlRequest.httpMethod = request.method.isEmpty ? "GET" : request.method
        urlRequest.httpShouldHandleCookies = false
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        if let body = request.body, !body.isEmpty {
            urlRequest.httpBody = body
        }

        do {
            let (data, response) = try await session.data(for: urlRequest)
            guard let http = response as? HTTPURLResponse else {
                return .failure(id: request.id, URLError(.badServerResponse))
            }
            var headers: [String: String] = [:]
            for (name, value) in http.allHeaderFields {
                headers["\(name)"] = "\(value)"
            }
            return RemoteExecutionResult(id: request.id, statusCode: http.statusCode, headers: headers, body: data)
        } catch {
            return .failure(id: request.id, error)
        }
    }
}

/// Decides what happens to a request handed over by an app: the first matching rule may modify it
/// or answer it; otherwise it is sent as it is.
struct ExecutionEngine: Sendable {

    /// Sends a request for real. Replaced in tests.
    var perform: @Sendable (RemoteExecutionRequest) async -> RemoteExecutionResult

    init(perform: @escaping @Sendable (RemoteExecutionRequest) async -> RemoteExecutionResult = HTTPExecutor().perform) {
        self.perform = perform
    }

    /// - parameter bodies: Finds the body files of the rules. They are read for each request, so that
    ///   a file edited in another app applies right away.
    func run(_ request: RemoteExecutionRequest, rules: [MockRule], bodies: MockBodyResolver) async -> (result: RemoteExecutionResult, note: RecordNote?) {
        guard let rule = rules.first(where: { $0.isEnabled && $0.hasEffect && $0.matches(url: request.url, method: request.method) }) else {
            return (await perform(request), nil)
        }

        if rule.mocksResponse {
            if rule.delayMilliseconds > 0 {
                try? await Task.sleep(for: .milliseconds(rule.delayMilliseconds))
            }
            var body = Data()
            var problem: String?
            if !rule.responseBodyPath.isEmpty {
                if let data = bodies.data(at: rule.responseBodyPath) {
                    body = data
                } else {
                    problem = "Its body file was not found (\(rule.responseBodyPath)): the body is empty."
                }
            }
            return (rule.mockedResult(id: request.id, body: body), .mocked(rule: rule.displayName, problem: problem))
        }

        var replacement: Data?
        var problem: String?
        if rule.replacesRequestBody {
            if rule.requestBodyPath.isEmpty {
                replacement = Data()
            } else if let data = bodies.data(at: rule.requestBodyPath) {
                replacement = data
            } else {
                problem = "Its body file was not found (\(rule.requestBodyPath)): the body of the app was sent."
            }
        }
        let modified = rule.applied(to: request, replacementBody: replacement)
        let result = await perform(modified)
        return (result, .modified(rule: rule.displayName, sentTo: modified.url == request.url ? nil : modified.url, problem: problem))
    }
}
