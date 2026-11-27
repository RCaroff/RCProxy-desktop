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
    @State private var selection: Int?

    var body: some View {
        List(selection: $selection) {
            ForEach(tree.rows, id: \.self) { identifier in
                if let node = tree.node(identifier) {
                    JSONRow(node: node, isExpanded: tree.isExpanded(identifier)) { recursive in
                        tree.toggle(identifier, recursive: recursive)
                    }
                    .listRowInsets(EdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 8))
                    .listRowSeparator(.hidden)
                    .tag(identifier)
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
            if let identifier = identifiers.first {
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
        .help(tooltip)
    }

    private var label: Text {
        var text = Text("")
        if let key = node.key {
            text = Text(JSONValue.quoted(key)).foregroundStyle(.primary) + Text(": ").foregroundStyle(.secondary)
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
            return Text(node.value.displayText).foregroundStyle(Color.green)
        case .number:
            return Text(node.value.displayText).foregroundStyle(Color.orange)
        case .bool, .null:
            return Text(node.value.displayText).foregroundStyle(Color.purple)
        }
    }

    /// Long strings are truncated in the tree: show them entirely on hover.
    private var tooltip: String {
        if case .string(let string) = node.value, string.count > 60 {
            return String(string.prefix(2_000))
        }
        return ""
    }
}
