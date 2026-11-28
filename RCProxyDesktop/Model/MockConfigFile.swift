//
//  MockConfigFile.swift
//  RCProxy Desktop
//
//  The configuration file of the mocks: the rules, as JSON meant to be read, edited by hand and shared.
//
//      {
//        "version": 1,
//        "rules": [
//          {
//            "id": "6F1C…",
//            "name": "Home, empty",
//            "enabled": true,
//            "baseURL": "*.example.com",          // a host, optionally with a scheme and a port; `*` for any characters
//            "path": "/v1/home",    // optional: every path without it; `*` a segment, `**` anything
//            "method": "GET",                 // optional: any method without it
//            "response": {                    // optional: mocks the response
//              "enabled": true,
//              "status": 200,
//              "delay": 0,                    // milliseconds
//              "headers": "mocks/*.example.com/v1/home/response-headers.json",
//              "body": "mocks/*.example.com/v1/home/response-body.json"
//            },
//            "request": {                     // optional: modifies the request before it is sent
//              "enabled": true,
//              "host": "staging.example.com",
//              "url": "",
//              "headers": { "X-Env": "staging", "Authorization": "" },
//              "replaceBody": true,
//              "body": "mocks/*.example.com/v1/home/request-body.json"
//            }
//          }
//        ]
//      }
//
//  Bodies are paths of JSON files: relative to the configuration file, absolute, or starting with `~`.
//  The headers of a response too: a JSON object, a header per member. They may also be written in the
//  configuration file itself, as an object (`"headers": { "Content-Type": "application/json" }`).
//  The app keeps them in a `mocks` folder next to the configuration, in folders that follow the URL.
//  Every key but `rules` is optional, and unknown keys are ignored. Rules written with `match` and
//  `pattern` (before the base URL and the path) are converted.
//

import Foundation
import RCProxyCore

enum MockConfigFile {

    static let defaultName = "mocks.json"
    static let version = 1

    struct ReadError: Error, LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { message }
    }

    // MARK: Writing

    static func encode(_ rules: [MockRule]) -> String {
        let document = JSONValue.object([
            JSONMember(key: "version", value: .number(String(version))),
            JSONMember(key: "rules", value: .array(rules.map(encode)))
        ])
        return document.serialized() + "\n"
    }

    private static func encode(_ rule: MockRule) -> JSONValue {
        let pristine = MockRule()
        var members = [
            JSONMember(key: "id", value: .string(rule.id.uuidString)),
            JSONMember(key: "name", value: .string(rule.name)),
            JSONMember(key: "enabled", value: .bool(rule.isEnabled)),
            JSONMember(key: "baseURL", value: .string(rule.baseURL))
        ]
        if !rule.path.isEmpty {
            members.append(JSONMember(key: "path", value: .string(rule.path)))
        }
        if !rule.method.isEmpty {
            members.append(JSONMember(key: "method", value: .string(rule.method)))
        }

        // Sections that were never touched are left out, so that the file stays short.
        let hasResponse = rule.mocksResponse || rule.statusCode != pristine.statusCode || rule.delayMilliseconds != 0
            || !rule.responseBodyPath.isEmpty || !rule.responseHeadersPath.isEmpty
            || rule.responseHeaders.dictionary != pristine.responseHeaders.dictionary
        if hasResponse {
            var response = [
                JSONMember(key: "enabled", value: .bool(rule.mocksResponse)),
                JSONMember(key: "status", value: .number(String(rule.statusCode)))
            ]
            if rule.delayMilliseconds != 0 {
                response.append(JSONMember(key: "delay", value: .number(String(rule.delayMilliseconds))))
            }
            // The headers are in their own file, when the rule has one.
            response.append(JSONMember(
                key: "headers",
                value: rule.responseHeadersPath.isEmpty ? encode(rule.responseHeaders) : .string(rule.responseHeadersPath)
            ))
            if !rule.responseBodyPath.isEmpty {
                response.append(JSONMember(key: "body", value: .string(rule.responseBodyPath)))
            }
            members.append(JSONMember(key: "response", value: .object(response)))
        }

        let hasRequest = rule.modifiesRequest || !rule.requestHost.isEmpty || !rule.requestURL.isEmpty
            || !rule.requestHeaders.dictionary.isEmpty || rule.replacesRequestBody || !rule.requestBodyPath.isEmpty
        if hasRequest {
            var request = [JSONMember(key: "enabled", value: .bool(rule.modifiesRequest))]
            if !rule.requestHost.isEmpty {
                request.append(JSONMember(key: "host", value: .string(rule.requestHost)))
            }
            if !rule.requestURL.isEmpty {
                request.append(JSONMember(key: "url", value: .string(rule.requestURL)))
            }
            if !rule.requestHeaders.dictionary.isEmpty {
                request.append(JSONMember(key: "headers", value: encode(rule.requestHeaders)))
            }
            if rule.replacesRequestBody || !rule.requestBodyPath.isEmpty {
                request.append(JSONMember(key: "replaceBody", value: .bool(rule.replacesRequestBody)))
            }
            if !rule.requestBodyPath.isEmpty {
                request.append(JSONMember(key: "body", value: .string(rule.requestBodyPath)))
            }
            members.append(JSONMember(key: "request", value: .object(request)))
        }
        return .object(members)
    }

    private static func encode(_ headers: [HeaderField]) -> JSONValue {
        .object(headers.compactMap { field in
            let name = field.name.trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : JSONMember(key: name, value: .string(field.value))
        })
    }

    // MARK: Reading

    /// Reads the rules of a configuration file. Lenient with what is missing or unknown; fails only
    /// when the file is not JSON, or holds no list of rules.
    static func decode(_ data: Data) throws -> [MockRule] {
        let document: JSONValue
        do {
            document = try JSONValue(data: data)
        } catch let error as JSONParseError {
            let text = String(decoding: data, as: UTF8.self)
            let position = JSONSyntax.position(ofByteOffset: error.offset, in: text)
            throw ReadError(message: "Not valid JSON: \(error.message), line \(position.line), column \(position.column).")
        }

        let entries: [JSONValue]
        if case .array(let values) = document {
            entries = values
        } else if case .array(let values)? = document.member("rules") {
            entries = values
        } else {
            throw ReadError(message: "No “rules” list in the file.")
        }
        return entries.compactMap(decodeRule)
    }

    private static func decodeRule(_ value: JSONValue) -> MockRule? {
        guard case .object = value else { return nil }
        var rule = MockRule()
        rule.id = value.member("id")?.text.flatMap(UUID.init(uuidString:)) ?? UUID()
        rule.name = value.member("name")?.text ?? ""
        rule.isEnabled = value.member("enabled")?.flag ?? true
        if let baseURL = value.member("baseURL")?.text {
            rule.baseURL = baseURL
            rule.path = value.member("path")?.text ?? ""
        } else {
            let target = MockRule.legacyTarget(match: value.member("match")?.text, pattern: value.member("pattern")?.text ?? "")
            rule.baseURL = target.baseURL
            rule.path = target.path
        }
        rule.method = value.member("method")?.text ?? ""

        if let response = value.member("response"), case .object = response {
            rule.mocksResponse = response.member("enabled")?.flag ?? true
            rule.statusCode = response.member("status")?.integer ?? rule.statusCode
            rule.delayMilliseconds = max(0, response.member("delay")?.integer ?? 0)
            if let path = response.member("headers")?.text {
                // Read from the file by the store.
                rule.responseHeadersPath = path
                rule.responseHeaders = []
            } else if let headers = response.member("headers") {
                rule.responseHeaders = decodeHeaders(headers)
            }
            rule.responseBodyPath = response.member("body")?.text ?? ""
        }

        if let request = value.member("request"), case .object = request {
            rule.modifiesRequest = request.member("enabled")?.flag ?? true
            rule.requestHost = request.member("host")?.text ?? ""
            rule.requestURL = request.member("url")?.text ?? ""
            if let headers = request.member("headers") {
                rule.requestHeaders = decodeHeaders(headers)
            }
            rule.requestBodyPath = request.member("body")?.text ?? ""
            rule.replacesRequestBody = request.member("replaceBody")?.flag ?? !rule.requestBodyPath.isEmpty
        }
        return rule
    }

    // MARK: Headers files

    /// The content of a headers file: an object, a header per member, in order.
    static func headersFileContent(_ headers: [HeaderField]) -> String {
        encode(headers).serialized() + "\n"
    }

    /// Reads a headers file. Fails when it is not JSON, or not an object.
    static func decodeHeadersFile(_ data: Data) throws -> [HeaderField] {
        let value: JSONValue
        do {
            value = try JSONValue(data: data)
        } catch let error as JSONParseError {
            let text = String(decoding: data, as: UTF8.self)
            let position = JSONSyntax.position(ofByteOffset: error.offset, in: text)
            throw ReadError(message: "Not valid JSON: \(error.message), line \(position.line), column \(position.column).")
        }
        guard case .object = value else {
            throw ReadError(message: "The headers have to be a JSON object: { \"Content-Type\": \"application/json\" }.")
        }
        return decodeHeaders(value)
    }

    private static func decodeHeaders(_ value: JSONValue) -> [HeaderField] {
        guard case .object(let members) = value else { return [] }
        return members.map { member in
            HeaderField(name: member.key, value: member.value.text ?? (member.value == .null ? "" : member.value.copyText))
        }
    }
}

private extension JSONValue {
    func member(_ key: String) -> JSONValue? {
        guard case .object(let members) = self else { return nil }
        return members.first { $0.key == key }?.value
    }

    var text: String? {
        if case .string(let string) = self { return string }
        return nil
    }

    var flag: Bool? {
        if case .bool(let bool) = self { return bool }
        return nil
    }

    var integer: Int? {
        guard case .number(let number) = self else { return nil }
        return Int(number) ?? Double(number).map { Int($0) }
    }
}
