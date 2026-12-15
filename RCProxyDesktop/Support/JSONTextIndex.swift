//
//  JSONTextIndex.swift
//  RCProxy Desktop
//

import Foundation

/// Where each node of `JSONNode.flatten` is written in a JSON text, to show a tree node in the text:
/// an object member from its key to the end of its value, an array element as its value.
/// Ranges are in the same order as `flatten` and count UTF-16 units, as the text view does.
enum JSONTextIndex {

    /// nil when the text isn't valid JSON.
    static func ranges(in text: String) -> [NSRange]? {
        var scanner = Scanner(units: Array(text.utf16))
        var ranges: [NSRange] = []
        scanner.skipWhitespace()
        let start = scanner.position
        switch scanner.peek {
        case UInt16(UInt8(ascii: "{")), UInt16(UInt8(ascii: "[")):
            // `flatten` lists the root's children, or the root itself when it is empty.
            guard scanner.value(recordFrom: nil, into: &ranges) else { return nil }
            if ranges.isEmpty { ranges.append(NSRange(location: start, length: scanner.position - start)) }
        case nil:
            return nil
        default:
            guard scanner.value(recordFrom: start, into: &ranges) else { return nil }
        }
        return ranges
    }

    private struct Scanner {
        let units: [UInt16]
        var position = 0

        var peek: UInt16? { position < units.count ? units[position] : nil }

        mutating func skipWhitespace() {
            while let unit = peek, unit == 0x20 || unit == 0x0A || unit == 0x0D || unit == 0x09 { position += 1 }
        }

        mutating func consume(_ character: Unicode.Scalar) -> Bool {
            guard peek == UInt16(character.value) else { return false }
            position += 1
            return true
        }

        /// Reads a value. With `recordFrom`, appends its range (from that position) before the ranges of its children.
        mutating func value(recordFrom start: Int?, into ranges: inout [NSRange]) -> Bool {
            var slot: Int?
            if let start {
                slot = ranges.count
                ranges.append(NSRange(location: start, length: 0))
            }
            let ok: Bool
            switch peek {
            case UInt16(UInt8(ascii: "{")): ok = object(into: &ranges)
            case UInt16(UInt8(ascii: "[")): ok = array(into: &ranges)
            case UInt16(UInt8(ascii: "\"")): ok = string()
            case nil: ok = false
            default: ok = literal()
            }
            if let slot { ranges[slot].length = position - ranges[slot].location }
            return ok
        }

        private mutating func object(into ranges: inout [NSRange]) -> Bool {
            position += 1
            skipWhitespace()
            if consume("}") { return true }
            while true {
                skipWhitespace()
                let keyStart = position
                guard string() else { return false }
                skipWhitespace()
                guard consume(":") else { return false }
                skipWhitespace()
                guard value(recordFrom: keyStart, into: &ranges) else { return false }
                skipWhitespace()
                if consume(",") { continue }
                return consume("}")
            }
        }

        private mutating func array(into ranges: inout [NSRange]) -> Bool {
            position += 1
            skipWhitespace()
            if consume("]") { return true }
            while true {
                skipWhitespace()
                guard value(recordFrom: position, into: &ranges) else { return false }
                skipWhitespace()
                if consume(",") { continue }
                return consume("]")
            }
        }

        private mutating func string() -> Bool {
            guard consume("\"") else { return false }
            while let unit = peek {
                position += 1
                if unit == UInt16(UInt8(ascii: "\\")) {
                    position += 1
                } else if unit == UInt16(UInt8(ascii: "\"")) {
                    return true
                }
            }
            return false
        }

        /// A number, `true`, `false` or `null`.
        private mutating func literal() -> Bool {
            let start = position
            while let unit = peek, !(unit == UInt16(UInt8(ascii: ",")) || unit == UInt16(UInt8(ascii: "]")) || unit == UInt16(UInt8(ascii: "}"))
                                     || unit == 0x20 || unit == 0x0A || unit == 0x0D || unit == 0x09) {
                position += 1
            }
            return position > start
        }
    }
}
