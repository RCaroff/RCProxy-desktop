//
//  FindModel.swift
//  RCProxy Desktop
//

import Foundation
import Observation

/// Find in a JSON document shown as text and as a tree: occurrences are highlighted, not filtered, and the find bar
/// moves from one to the next in each.
@MainActor
@Observable
final class FindModel {

    /// Where Return (and ⌘G) moves: the pane whose arrows were used last, or the one displayed.
    enum Scope: String { case text, tree }

    private(set) var isActive = false
    var query = "" {
        didSet { if query != oldValue { recompute(navigate: true) } }
    }
    private(set) var scope: Scope = .text
    /// Occurrences in the text (UTF-16 ranges, as the text view counts them).
    private(set) var textMatches: [NSRange] = []
    private(set) var textMatchIndex: Int?
    /// Bumped when the find bar moves to a text occurrence: the editor then selects it and scrolls to it.
    private(set) var textNavigation = 0
    private(set) var treeMatchIndex: Int?
    /// Tree node of the current occurrence, selected and scrolled to.
    private(set) var focusedTreeNode: Int?

    /// Text of the tree node last double-clicked, highlighted and scrolled to in the text.
    private(set) var revealedRange: NSRange?
    /// Bumped at each double-click, even on the same node: the text scrolls back to it.
    private(set) var revealNavigation = 0

    @ObservationIgnored private var text = ""
    /// Range of each tree node in the text, computed at the first double-click on a document.
    @ObservationIgnored private var nodeRanges: [NSRange]?
    @ObservationIgnored private weak var tree: JSONTreeModel?

    static let maxTextMatches = 5_000

    var treeMatchCount: Int { tree?.matchIDs.count ?? 0 }
    var hasQuery: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    func attach(_ tree: JSONTreeModel) {
        self.tree = tree
    }

    /// The document changed (typed, reloaded): occurrences follow, without moving to them.
    func documentDidChange(text: String) {
        if text != self.text {
            nodeRanges = nil
            revealedRange = nil
        }
        self.text = text
        recompute(navigate: false)
    }

    /// Shows a tree node in the text: highlighted and scrolled to. False when the text doesn't match the tree.
    @discardableResult
    func revealInText(_ node: Int) -> Bool {
        if nodeRanges == nil { nodeRanges = JSONTextIndex.ranges(in: text) }
        guard let ranges = nodeRanges, ranges.count == tree?.nodes.count, ranges.indices.contains(node) else { return false }
        revealedRange = ranges[node]
        revealNavigation += 1
        return true
    }

    func start() {
        isActive = true
    }

    func stop() {
        isActive = false
        query = ""
    }

    func setScope(_ scope: Scope) {
        self.scope = scope
    }

    /// Next (or previous) occurrence in a pane, wrapping around at the end.
    func move(in scope: Scope, forward: Bool) {
        self.scope = scope
        switch scope {
        case .text:
            guard !textMatches.isEmpty else { return }
            textMatchIndex = Self.step(textMatchIndex, count: textMatches.count, forward: forward)
            textNavigation += 1
        case .tree:
            guard treeMatchCount > 0 else { return }
            treeMatchIndex = Self.step(treeMatchIndex, count: treeMatchCount, forward: forward)
            focusTreeMatch()
        }
    }

    func move(forward: Bool) {
        move(in: scope, forward: forward)
    }

    static func step(_ index: Int?, count: Int, forward: Bool) -> Int {
        guard let index else { return forward ? 0 : count - 1 }
        return (index + (forward ? 1 : -1) + count) % count
    }

    /// `navigate`: the query changed, so both panes go to their first occurrence.
    private func recompute(navigate: Bool) {
        textMatches = Self.ranges(of: query, in: text, limit: Self.maxTextMatches)
        tree?.setHighlightQuery(query)
        let treeCount = treeMatchCount
        if navigate {
            textMatchIndex = textMatches.isEmpty ? nil : 0
            treeMatchIndex = treeCount == 0 ? nil : 0
            if textMatchIndex != nil { textNavigation += 1 }
            focusTreeMatch()
        } else {
            textMatchIndex = textMatches.isEmpty ? nil : min(textMatchIndex ?? 0, textMatches.count - 1)
            treeMatchIndex = treeCount == 0 ? nil : min(treeMatchIndex ?? 0, treeCount - 1)
            if treeMatchIndex == nil { focusedTreeNode = nil }
        }
    }

    private func focusTreeMatch() {
        guard let tree, let index = treeMatchIndex, tree.matchIDs.indices.contains(index) else {
            focusedTreeNode = nil
            return
        }
        let node = tree.matchIDs[index]
        tree.reveal(node)
        focusedTreeNode = node
    }

    /// Case-insensitive occurrences of `query` in `text`.
    static func ranges(of query: String, in text: String, limit: Int) -> [NSRange] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return [] }
        let string = text as NSString
        var ranges: [NSRange] = []
        var searchRange = NSRange(location: 0, length: string.length)
        while ranges.count < limit {
            let found = string.range(of: query, options: [.caseInsensitive], range: searchRange)
            guard found.location != NSNotFound, found.length > 0 else { break }
            ranges.append(found)
            let next = NSMaxRange(found)
            searchRange = NSRange(location: next, length: string.length - next)
        }
        return ranges
    }
}

/// When several documents are on screen (a request's body next to its response's), ⌘F goes to the one the pointer
/// was over last.
@MainActor
@Observable
final class FindTarget {
    static let shared = FindTarget()
    var current: UUID?

    func takesShortcuts(_ id: UUID) -> Bool {
        current == nil || current == id
    }
}
