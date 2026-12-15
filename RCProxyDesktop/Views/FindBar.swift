//
//  FindBar.swift
//  RCProxy Desktop
//

import SwiftUI

/// Find bar over a JSON document: the query, then for each pane shown its occurrences (“Text 3 of 12”) and arrows.
/// Return / ⇧Return move through the pane used last; Escape or Done closes the bar.
struct FindBar: View {
    @Bindable var find: FindModel
    /// Panes whose occurrences are counted.
    let scopes: [FindModel.Scope]
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(scopes.count > 1 ? "Find in the text and the tree" : "Find", text: $find.query)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 320)
                .focused(isFocused)
                .onKeyPress(.return, phases: .down) { press in
                    find.move(forward: !press.modifiers.contains(.shift))
                    return .handled
                }
                .onExitCommand { find.stop() }
            ForEach(scopes, id: \.self) { scope in
                counter(scope)
            }
            Spacer(minLength: 0)
            Button("Done") { find.stop() }
        }
        .labelsHidden()
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func counter(_ scope: FindModel.Scope) -> some View {
        let count = scope == .text ? find.textMatches.count : find.treeMatchCount
        let index = scope == .text ? find.textMatchIndex : find.treeMatchIndex
        let capped = scope == .text && count >= FindModel.maxTextMatches
        let title = scope == .text ? "Text" : "Tree"
        // With one pane, its name adds nothing.
        let isActive = scopes.count > 1 && find.scope == scope
        return HStack(spacing: 4) {
            if scopes.count > 1 {
                Text(title).fontWeight(isActive ? .semibold : .regular)
            }
            Text(count == 0 ? (find.hasQuery ? "No match" : "—") : "\(index.map { $0 + 1 } ?? 0) of \(count)\(capped ? "+" : "")")
                .monospacedDigit()
                .foregroundStyle(count == 0 && find.hasQuery ? .orange : .secondary)
            Button {
                find.move(in: scope, forward: false)
            } label: {
                Image(systemName: "chevron.up")
            }
            .help("Previous occurrence (⇧Return)")
            Button {
                find.move(in: scope, forward: true)
            } label: {
                Image(systemName: "chevron.down")
            }
            .help("Next occurrence (Return)")
        }
        .buttonStyle(.borderless)
        .disabled(count == 0)
        .foregroundStyle(isActive ? Color.accentColor : .primary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(isActive && count > 0 ? Color.accentColor.opacity(0.12) : .clear, in: Capsule())
    }
}

/// ⌘F opens the find bar, ⌘G / ⇧⌘G move to the next / previous occurrence: buttons for a toolbar.
struct FindButtons: View {
    let find: FindModel
    /// Off when another document on screen takes the shortcuts.
    var takesShortcuts = true
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Image(systemName: "magnifyingglass")
        }
        .help("Find (⌘F); Return and ⇧Return, or ⌘G and ⇧⌘G, move between occurrences")
        .keyboardShortcut(takesShortcuts ? KeyboardShortcut("f") : nil)
        Button("Next Occurrence") { find.move(forward: true) }
            .keyboardShortcut(takesShortcuts ? KeyboardShortcut("g") : nil)
            .frame(width: 0)
            .opacity(0)
            .accessibilityHidden(true)
        Button("Previous Occurrence") { find.move(forward: false) }
            .keyboardShortcut(takesShortcuts ? KeyboardShortcut("g", modifiers: [.command, .shift]) : nil)
            .frame(width: 0)
            .opacity(0)
            .accessibilityHidden(true)
    }
}
