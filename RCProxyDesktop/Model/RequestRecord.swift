//
//  RequestRecord.swift
//  RCProxy Desktop
//

import Foundation
import RCProxyCore

/// A request as shown in the table: the item received from the device, plus the values
/// derived from it once, so that sorting and filtering stay cheap.
struct RequestRecord: Identifiable, Sendable {
    let item: RequestItem
    /// Set when this Mac had a say in the request: resent, modified or mocked.
    let note: RecordNote?

    let host: String
    let path: String
    let query: String
    /// Lowercased text the search field matches against.
    let searchableText: String

    var id: String { item.id }
    var date: Date { item.date }
    var method: String { item.method }
    var statusCode: Int { item.statusCode }

    init(_ item: RequestItem, note: RecordNote? = nil) {
        self.item = item
        self.note = note
        let components = URLComponents(string: item.fullURL)
        host = components?.host ?? ""
        let path = components?.path ?? ""
        self.path = path.isEmpty ? (components == nil ? item.fullURL : "/") : path
        query = components?.percentEncodedQuery ?? ""
        searchableText = "\(item.method) \(item.fullURL) \(item.statusCode)".lowercased()
    }

    var state: State {
        if item.statusCode != 0 {
            return item.statusCode >= 400 ? .httpError : (item.statusCode >= 300 ? .redirect : .success)
        }
        return item.errorDescription == nil ? .pending : .failed
    }

    enum State {
        case pending, success, redirect, httpError, failed
    }

    var statusText: String {
        switch state {
        case .pending: return "…"
        case .failed: return "ERR"
        default: return String(item.statusCode)
        }
    }

    /// Size of the response body, in bytes.
    var responseSize: Int { item.responseBodyData?.count ?? 0 }

    // Sort keys: optionals do not sort well in a table.
    var sortableDuration: Double { item.duration ?? -1 }

    var durationText: String {
        guard let duration = item.duration else { return "" }
        if duration < 1 {
            return "\(Int((duration * 1000).rounded())) ms"
        }
        return String(format: "%.2f s", duration)
    }

    @MainActor
    var sizeText: String {
        guard item.responseBodyData != nil else { return "" }
        return Formatters.byteCount(responseSize)
    }

    @MainActor
    var timeText: String {
        Formatters.time.string(from: item.date)
    }

    var pathAndQuery: String {
        query.isEmpty ? path : "\(path)?\(query)"
    }

    /// Base name for the files exported from this request, e.g. `api-starships`.
    var exportName: String {
        let name = path
            .split(separator: "/")
            .joined(separator: "-")
            .replacingOccurrences(of: ":", with: "-")
        return name.isEmpty ? (host.isEmpty ? "request" : host) : name
    }
}

/// Which requests are listed.
enum StatusFilter: String, CaseIterable, Identifiable {
    case all, success, errors

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .success: return "Success"
        case .errors: return "Errors"
        }
    }

    func matches(_ record: RequestRecord) -> Bool {
        switch self {
        case .all: return true
        case .success: return record.item.isSuccess
        case .errors: return record.item.isError
        }
    }
}
