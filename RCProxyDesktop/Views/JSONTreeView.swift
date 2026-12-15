//
//  JSONTreeView.swift
//  RCProxy Desktop
//

import AppKit
import SwiftUI
import RCProxyCore

/// A JSON document as a tree whose nodes can be expanded and collapsed.
///
/// Click a chevron to expand a node (⌥-click to expand everything below it), double-click a line or
/// use the ← and → keys. Lines can be copied with ⌘C or from their contextual menu.
struct JSONTreeView: View {

    let tree: JSONTreeModel
    /// Node to select and scroll to (current occurrence of the find bar).
    var focusedNode: Int? = nil
    /// Double-click on a line: shows the node in the text when set; otherwise expands or collapses it.
    var onDoubleClick: ((Int) -> Void)? = nil
    @State private var selection: Int?

    var body: some View {
        ScrollViewReader { proxy in
            list
                .onChange(of: focusedNode) { _, node in
                    guard let node else { return }
                    selection = node
                    withAnimation(.easeInOut(duration: 0.15)) { proxy.scrollTo(node, anchor: .center) }
                }
        }
    }

    private var list: some View {
        List(selection: $selection) {
            ForEach(tree.rows, id: \.self) { identifier in
                if let node = tree.node(identifier) {
                    JSONRow(node: node, isExpanded: tree.isExpanded(identifier), highlight: tree.highlightQuery,
                               isCurrentMatch: identifier == focusedNode) { recursive in
                        tree.toggle(identifier, recursive: recursive)
                    }
                    .listRowInsets(EdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 8))
                    .listRowSeparator(.hidden)
                    .tag(identifier)
                    .id(identifier)
                }
            }
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 20)
        .overlay {
            if tree.rows.isEmpty, tree.isFiltering {
                ContentUnavailableView.search(text: tree.filter)
            }
        }
        .contextMenu(forSelectionType: Int.self) { identifiers in
            if let node = identifiers.first.flatMap({ tree.node($0) }) {
                menu(for: node)
            }
        } primaryAction: { identifiers in
            guard let identifier = identifiers.first else { return }
            if let onDoubleClick {
                onDoubleClick(identifier)
            } else {
                tree.toggle(identifier)
            }
        }
        .onCopyCommand {
            guard let node = selection.flatMap({ tree.node($0) }) else { return [] }
            return [NSItemProvider(object: node.value.copyText as NSString)]
        }
        .onKeyPress(.rightArrow) {
            guard let selection, let node = tree.node(selection), node.isExpandable else { return .ignored }
            tree.setExpanded(true, selection)
            return .handled
        }
        .onKeyPress(.leftArrow) {
            guard let selection, let node = tree.node(selection) else { return .ignored }
            if node.isExpandable, tree.isExpanded(selection), !tree.isFiltering {
                tree.setExpanded(false, selection)
            } else if let parent = node.parent {
                self.selection = parent
            }
            return .handled
        }
    }

    @ViewBuilder
    private func menu(for node: JSONNode) -> some View {
        if let onDoubleClick {
            Button("Show in Text") { onDoubleClick(node.id) }
            Divider()
        }
        Button(node.value.isContainer ? "Copy as JSON" : "Copy Value") {
            Pasteboard.copy(node.value.copyText)
        }
        if let key = node.key {
            Button("Copy Key") { Pasteboard.copy(key) }
        }
        Button("Copy Path") { Pasteboard.copy(node.path(in: tree.nodes)) }

        if node.isExpandable, !tree.isFiltering {
            Divider()
            Button("Expand All Children") { tree.setExpanded(true, node.id, recursive: true) }
            Button("Collapse All Children") { tree.setExpanded(false, node.id, recursive: true) }
        }
    }
}

private struct JSONRow: View {
    let node: JSONNode
    let isExpanded: Bool
    /// Lowercased text to highlight in the key and the value (find bar); empty for none.
    var highlight = ""
    var isCurrentMatch = false
    /// The parameter tells whether the whole subtree should follow.
    let toggle: (Bool) -> Void

    var body: some View {
        HStack(spacing: 2) {
            Color.clear
                .frame(width: CGFloat(node.depth) * 14, height: 1)

            if node.isExpandable {
                Button {
                    toggle(NSEvent.modifierFlags.contains(.option))
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 16, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Color.clear
                    .frame(width: 16, height: 1)
            }

            label
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 0)
        }
        .background(isCurrentMatch ? Color.orange.opacity(0.28) : .clear, in: RoundedRectangle(cornerRadius: 3))
        .help(tooltip)
    }

    private var label: Text {
        var text = Text("")
        if let key = node.key {
            text = marked(RCProxyCore.JSONValue.quoted(key), color: .primary) + Text(": ").foregroundStyle(.secondary)
        } else if let index = node.index {
            text = Text("\(index)").foregroundStyle(.tertiary) + Text(": ").foregroundStyle(.secondary)
        }
        return text + valueText
    }

    private var valueText: Text {
        switch node.value {
        case .object(let members):
            return Text(members.isEmpty ? "{}" : "{ \(members.count) \(members.count == 1 ? "key" : "keys") }")
                .foregroundStyle(.secondary)
        case .array(let elements):
            return Text(elements.isEmpty ? "[]" : "[ \(elements.count) \(elements.count == 1 ? "item" : "items") ]")
                .foregroundStyle(.secondary)
        case .string:
            return marked(node.value.displayText, color: .green)
        case .number:
            return marked(node.value.displayText, color: .orange)
        case .bool, .null:
            return marked(node.value.displayText, color: .purple)
        }
    }

    /// The text in its color, with the occurrences of the find bar's query on a yellow background.
    private func marked(_ string: String, color: Color) -> Text {
        var attributed = AttributedString(string)
        attributed.foregroundColor = color
        if !highlight.isEmpty {
            var searchStart = string.startIndex
            while searchStart < string.endIndex,
                  let range = string.range(of: highlight, options: .caseInsensitive, range: searchStart..<string.endIndex) {
                if let lower = AttributedString.Index(range.lowerBound, within: attributed),
                   let upper = AttributedString.Index(range.upperBound, within: attributed) {
                    attributed[lower..<upper].backgroundColor = Color.yellow.opacity(0.45)
                }
                searchStart = range.upperBound
            }
        }
        return Text(attributed)
    }

    /// Long strings are truncated in the tree: show them entirely on hover.
    private var tooltip: String {
        if case .string(let string) = node.value, string.count > 60 {
            return String(string.prefix(2_000))
        }
        return ""
    }
}
