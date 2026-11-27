//
//  RequestDraft.swift
//  RCProxy Desktop
//

import Foundation
import RCProxyCore

/// A request being edited before it is sent from this Mac.
struct RequestDraft: Identifiable, Sendable {

    static let commonMethods = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]

    let id = UUID()
    /// The device whose list receives the request.
    let deviceID: String
    var method: String
    var url: String
    var headers: [HeaderField]
    var body: String
    /// The original body when it is not text: sent as it is, since it cannot be edited.
    var binaryBody: Data?

    init(resending item: RequestItem, deviceID: String) {
        self.deviceID = deviceID
        method = item.method.isEmpty ? "GET" : item.method
        url = item.fullURL
        // Computed for the body that is actually sent.
        headers = HeaderField.fields(from: item.requestHeaders.filter { $0.key.caseInsensitiveCompare("Content-Length") != .orderedSame })
        if let data = item.requestBodyData, !data.isEmpty {
            if let text = String(data: data, encoding: .utf8) {
                body = text
            } else {
                body = ""
                binaryBody = data
            }
        } else {
            body = ""
        }
    }

    var bodyData: Data? {
        if let binaryBody { return binaryBody }
        return body.isEmpty ? nil : Data(body.utf8)
    }

    /// What prevents the request from being sent, if anything.
    var problem: String? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed), let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https", !(components.host ?? "").isEmpty else {
            return "Enter a complete http or https URL."
        }
        if method.trimmingCharacters(in: .whitespaces).isEmpty { return "Enter a method." }
        return nil
    }

    func makeRequest(id: String, timeout: TimeInterval = 60) -> RemoteExecutionRequest {
        RemoteExecutionRequest(
            id: id,
            url: url.trimmingCharacters(in: .whitespacesAndNewlines),
            method: method.trimmingCharacters(in: .whitespaces).uppercased(),
            headers: headers.dictionary,
            body: bodyData,
            timeout: timeout
        )
    }
}

extension RemoteExecutionRequest {
    /// The request as a cURL command.
    var cURL: String {
        func quoted(_ text: String) -> String {
            "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        var parts = ["curl -X \(method) \(quoted(url))"]
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) {
            parts.append("-H \(quoted("\(name): \(value)"))")
        }
        if let body, !body.isEmpty, let text = String(data: body, encoding: .utf8) {
            parts.append("--data-raw \(quoted(text))")
        }
        return parts.joined(separator: " \\\n  ")
    }
}
