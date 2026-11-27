//
//  BodyContent.swift
//  RCProxy Desktop
//

import AppKit
import Foundation
import RCProxyCore
import UniformTypeIdentifiers

/// What a request or response body turned out to be.
enum BodyContent: Sendable {
    case empty
    /// JSON: the nodes of the tree, and the pretty-printed text.
    case json(nodes: [JSONNode], text: String)
    case text(String)
    case image(Data)
    case binary(byteCount: Int)

    /// Decodes a body. Potentially slow for large bodies: call it off the main thread.
    static func decode(_ data: Data?, contentType: String?) -> BodyContent {
        guard let data, !data.isEmpty else { return .empty }

        if let value = try? JSONValue(data: data) {
            return .json(nodes: JSONNode.flatten(value), text: value.serialized())
        }
        if let contentType, contentType.lowercased().hasPrefix("image/"), NSImage(data: data) != nil {
            return .image(data)
        }
        if let text = String(data: data, encoding: .utf8) {
            return .text(text)
        }
        return .binary(byteCount: data.count)
    }

    /// The text to copy, when the body has one.
    var text: String? {
        switch self {
        case .json(_, let text), .text(let text): return text
        default: return nil
        }
    }
}

/// Text and export helpers for bodies, used by menus.
@MainActor
enum BodyText {

    /// Pretty-printed JSON when the body is JSON, the raw text otherwise.
    static func string(from data: Data?) -> String {
        guard let data, !data.isEmpty else { return "" }
        if let value = try? JSONValue(data: data) {
            return value.serialized()
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// Saves a body to a file chosen by the user. JSON bodies are saved pretty-printed.
    static func save(_ data: Data?, name: String) {
        guard let data, !data.isEmpty else { return }
        if let value = try? JSONValue(data: data) {
            Exporter.save(Data(value.serialized().utf8), suggestedName: "\(name).json", contentType: .json)
        } else if String(data: data, encoding: .utf8) != nil {
            Exporter.save(data, suggestedName: "\(name).txt", contentType: .plainText)
        } else {
            Exporter.save(data, suggestedName: name, contentType: .data)
        }
    }
}

extension [String: String] {
    /// Header lookup, ignoring the case of the name.
    func headerValue(_ name: String) -> String? {
        first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}
