//
//  JSONSyntax.swift
//  RCProxy Desktop
//
//  What the text of a body needs to be pleasant to read: the colors of its JSON tokens,
//  and where it stops being valid JSON.
//

import AppKit
import Foundation
import RCProxyCore

enum JSONSyntax {

    enum Kind: UInt8, Sendable {
        case key, string, number, literal, punctuation
    }

    /// A colored stretch of text. Offsets are UTF-16 code units, as `NSTextStorage` counts them.
    struct Token: Sendable, Equatable {
        let location: Int
        let length: Int
        let kind: Kind
    }

    /// Longer texts are displayed without colors: coloring them would freeze the window.
    static let maxHighlightedLength = 4_000_000

    /// Splits a text into JSON tokens. Purely lexical: it never fails, so that text being typed,
    /// or JSON that is slightly off, is colored as far as it makes sense.
    static func tokens(in text: String) -> [Token] {
        let units = Array(text.utf16)
        let count = units.count
        var tokens: [Token] = []
        tokens.reserveCapacity(count / 6)
        var index = 0

        while index < count {
            let unit = units[index]
            switch unit {
            case 0x22: // "
                let start = index
                var closed = false
                index += 1
                while index < count {
                    let character = units[index]
                    if character == 0x5C { // backslash: skip what it escapes
                        index += 2
                        continue
                    }
                    if character == 0x22 {
                        index += 1
                        closed = true
                        break
                    }
                    // An unterminated string stops at the end of its line.
                    if character == 0x0A { break }
                    index += 1
                }
                index = min(index, count)
                // A string followed by a colon is a key.
                var next = index
                while next < count, isWhitespace(units[next]) { next += 1 }
                let isKey = closed && next < count && units[next] == 0x3A
                tokens.append(Token(location: start, length: index - start, kind: isKey ? .key : .string))

            case 0x2D, 0x30...0x39: // - 0-9
                let start = index
                index += 1
                while index < count, isNumberPart(units[index]) { index += 1 }
                tokens.append(Token(location: start, length: index - start, kind: .number))

            case 0x61...0x7A, 0x41...0x5A: // a-z A-Z
                let start = index
                while index < count, isLetter(units[index]) { index += 1 }
                let word = String(utf16CodeUnits: Array(units[start..<index]), count: index - start)
                if word == "true" || word == "false" || word == "null" {
                    tokens.append(Token(location: start, length: index - start, kind: .literal))
                }

            case 0x7B, 0x7D, 0x5B, 0x5D, 0x3A, 0x2C: // { } [ ] : ,
                tokens.append(Token(location: index, length: 1, kind: .punctuation))
                index += 1

            default:
                index += 1
            }
        }
        return tokens
    }

    private static func isWhitespace(_ unit: UInt16) -> Bool {
        unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D
    }

    private static func isNumberPart(_ unit: UInt16) -> Bool {
        (0x30...0x39).contains(unit) || unit == 0x2E || unit == 0x65 || unit == 0x45 || unit == 0x2B || unit == 0x2D
    }

    private static func isLetter(_ unit: UInt16) -> Bool {
        (0x61...0x7A).contains(unit) || (0x41...0x5A).contains(unit)
    }

    /// Same colors as the JSON tree: green strings, orange numbers, purple literals.
    @MainActor
    static func color(for kind: Kind) -> NSColor {
        switch kind {
        case .key: return .systemBlue
        case .string: return .systemGreen
        case .number: return .systemOrange
        case .literal: return .systemPurple
        case .punctuation: return .secondaryLabelColor
        }
    }

    // MARK: Validity

    /// Why a text is not valid JSON, and where.
    struct Problem: Sendable, Equatable {
        let message: String
        /// 1-based.
        let line: Int
        /// 1-based, in characters.
        let column: Int

        var location: String { "line \(line), column \(column)" }
    }

    /// What a text being edited turned out to be.
    enum Check: Sendable {
        case empty
        case valid(JSONValue)
        case invalid(Problem)
    }

    static func check(_ text: String) -> Check {
        guard !text.allSatisfy(\.isWhitespace) else { return .empty }
        do {
            return .valid(try JSONValue(string: text))
        } catch let error as JSONParseError {
            let position = position(ofByteOffset: error.offset, in: text)
            return .invalid(Problem(message: error.message, line: position.line, column: position.column))
        } catch {
            return .invalid(Problem(message: error.localizedDescription, line: 1, column: 1))
        }
    }

    /// The line and column of a byte of the UTF-8 form of a text. Both are 1-based.
    static func position(ofByteOffset offset: Int, in text: String) -> (line: Int, column: Int) {
        var line = 1
        var column = 1
        var index = 0
        for byte in text.utf8 {
            if index >= offset { break }
            if byte == 0x0A {
                line += 1
                column = 1
            } else if byte & 0xC0 != 0x80 { // not a continuation byte: a new character
                column += 1
            }
            index += 1
        }
        return (line, column)
    }
}
