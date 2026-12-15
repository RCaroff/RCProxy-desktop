//
//  JSONTree.swift
//  RCProxy Desktop
//

import Foundation
import Observation
import RCProxyCore

/// A line of the JSON tree.
struct JSONNode: Identifiable, Sendable {
    /// Position of the node in the flattened document.
    let id: Int
    let depth: Int
    /// The key of an object member.
    let key: String?
    /// The position of an array element.
    let index: Int?
    let value: RCProxyCore.JSONValue
    let parent: Int?
    /// Identifier following the last descendant of the node.
    fileprivate(set) var subtreeEnd: Int

    var isExpandable: Bool { value.childCount > 0 }

    /// Flattens a document in display order. The root container itself is not listed: its children are.
    static func flatten(_ root: RCProxyCore.JSONValue) -> [JSONNode] {
        var nodes: [JSONNode] = []

        func visit(_ value: RCProxyCore.JSONValue, key: String?, index: Int?, depth: Int, parent: Int?) {
            let id = nodes.count
            nodes.append(JSONNode(id: id, depth: depth, key: key, index: index, value: value, parent: parent, subtreeEnd: id + 1))
            switch value {
            case .object(let members):
                for member in members {
                    visit(member.value, key: member.key, index: nil, depth: depth + 1, parent: id)
                }
            case .array(let elements):
                for (position, element) in elements.enumerated() {
                    visit(element, key: nil, index: position, depth: depth + 1, parent: id)
                }
            default:
                break
            }
            nodes[id].subtreeEnd = nodes.count
        }

        switch root {
        case .object(let members) where !members.isEmpty:
            for member in members {
                visit(member.value, key: member.key, index: nil, depth: 0, parent: nil)
            }
        case .array(let elements) where !elements.isEmpty:
            for (position, element) in elements.enumerated() {
                visit(element, key: nil, index: position, depth: 0, parent: nil)
            }
        default:
            visit(root, key: nil, index: nil, depth: 0, parent: nil)
        }
        return nodes
    }

    /// `results[2].name`
    func path(in nodes: [JSONNode]) -> String {
        var components: [String] = []
        var current: JSONNode? = self
        while let node = current {
            if let key = node.key {
                let isIdentifier = !key.isEmpty && key.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
                components.append(isIdentifier ? ".\(key)" : "[\(RCProxyCore.JSONValue.quoted(key))]")
            } else if let index = node.index {
                components.append("[\(index)]")
            }
            current = node.parent.flatMap { nodes.indices.contains($0) ? nodes[$0] : nil }
        }
        let path = components.reversed().joined()
        return path.hasPrefix(".") ? String(path.dropFirst()) : path
    }

    func matches(_ query: String) -> Bool {
        if let key, key.lowercased().contains(query) { return true }
        switch value {
        case .object, .array: return false
        default: return value.copyText.lowercased().contains(query)
        }
    }
}

/// Which lines of a JSON document are displayed: expansion state and search.
@MainActor
@Observable
final class JSONTreeModel {

    private(set) var nodes: [JSONNode] = []
    /// Identifiers of the displayed nodes, in order.
    private(set) var rows: [Int] = []
    private var expanded: Set<Int> = []

    var filter = "" {
        didSet {
            if filter != oldValue { rebuildRows() }
        }
    }

    var isFiltering: Bool {
        !filter.trimmingCharacters(in: .whitespaces).isEmpty
    }

    func load(_ nodes: [JSONNode]) {
        self.nodes = nodes
        matchIDs = highlightQuery.isEmpty ? [] : nodes.filter { $0.matches(highlightQuery) }.map(\.id)
        // Small documents are shown entirely; bigger ones start with their first level only.
        expanded = nodes.count <= 200 ? Set(nodes.filter(\.isExpandable).map(\.id)) : []
        rebuildRows()
    }

    func node(_ id: Int) -> JSONNode? {
        nodes.indices.contains(id) ? nodes[id] : nil
    }

    func isExpanded(_ id: Int) -> Bool {
        isFiltering || expanded.contains(id)
    }

    /// Expands or collapses a node. With `recursive`, its whole subtree follows.
    func toggle(_ id: Int, recursive: Bool = false) {
        setExpanded(!expanded.contains(id), id, recursive: recursive)
    }

    func setExpanded(_ isExpanded: Bool, _ id: Int, recursive: Bool = false) {
        guard let node = node(id), node.isExpandable else { return }
        let targets = recursive ? (id..<node.subtreeEnd).filter { nodes[$0].isExpandable } : [id]
        if isExpanded {
            expanded.formUnion(targets)
        } else {
            expanded.subtract(targets)
        }
        rebuildRows()
    }

    // MARK: Find (highlights instead of filtering)

    /// Lowercased query of the find bar; empty when it is closed.
    private(set) var highlightQuery = ""
    /// Nodes matching `highlightQuery`, in document order.
    private(set) var matchIDs: [Int] = []

    func setHighlightQuery(_ query: String) {
        let query = query.trimmingCharacters(in: .whitespaces).lowercased()
        highlightQuery = query
        matchIDs = query.isEmpty ? [] : nodes.filter { $0.matches(query) }.map(\.id)
    }

    /// Expands the ancestors of a node so that it is displayed.
    func reveal(_ id: Int) {
        guard var parent = node(id)?.parent else { return }
        var changed = false
        while true {
            if expanded.insert(parent).inserted { changed = true }
            guard let next = nodes[parent].parent else { break }
            parent = next
        }
        if changed { rebuildRows() }
    }

    func expandAll() {
        expanded = Set(nodes.filter(\.isExpandable).map(\.id))
        rebuildRows()
    }

    func collapseAll() {
        expanded = []
        rebuildRows()
    }

    private func rebuildRows() {
        let query = filter.trimmingCharacters(in: .whitespaces).lowercased()

        guard !query.isEmpty else {
            var visible: [Int] = []
            var position = 0
            while position < nodes.count {
                visible.append(position)
                let node = nodes[position]
                position = node.isExpandable && !expanded.contains(position) ? node.subtreeEnd : position + 1
            }
            rows = visible
            return
        }

        // Matching lines, plus their ancestors to keep them in context.
        var keep = [Bool](repeating: false, count: nodes.count)
        for node in nodes where node.matches(query) {
            var current: Int? = node.id
            while let identifier = current, !keep[identifier] {
                keep[identifier] = true
                current = nodes[identifier].parent
            }
        }
        rows = nodes.indices.filter { keep[$0] }
    }
}
