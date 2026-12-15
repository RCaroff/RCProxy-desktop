//
//  BodyView.swift
//  RCProxy Desktop
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A body: a collapsible tree for JSON, and its text with line numbers and JSON colors.
///
/// Read-only for the bodies of the requests. With a binding, the text can be edited (mocks): the tree then
/// shows what the text parses to, which is also how to check that it is valid JSON.
struct BodyView: View {

    enum Mode: String, CaseIterable, Identifiable {
        case tree, text, split
        var id: String { rawValue }
        var title: String {
            switch self {
            case .tree: "Tree"
            case .text: "Text"
            case .split: "Split"
            }
        }
    }

    private enum Source {
        case data(Data?, contentType: String?)
        case editable(Binding<String>)
    }

    private let source: Source
    /// Base name of the exported file, without extension.
    private let exportName: String
    /// Changes whenever the body is another one.
    private let identity: String

    @State private var content: BodyContent?
    @State private var tree = JSONTreeModel()
    /// Find bar (⌘F): occurrences highlighted in the displayed pane.
    @State private var find = FindModel()
    @FocusState private var isFindFieldFocused: Bool
    /// Identifies this document for ⌘F when several are on screen.
    @State private var findTargetID = UUID()
    /// Editable text only: where it stops being valid JSON.
    @State private var problem: JSONSyntax.Problem?
    @AppStorage("body.mode") private var readingMode: Mode = .tree
    @AppStorage("body.editingMode") private var editingMode: Mode = .text

    /// A body received from a device.
    init(data: Data?, contentType: String?, exportName: String, identity: String) {
        source = .data(data, contentType: contentType)
        self.exportName = exportName
        self.identity = identity
    }

    /// A body being written. `identity` tells bodies apart: the tree starts over when it changes.
    init(text: Binding<String>, exportName: String, identity: String) {
        source = .editable(text)
        self.exportName = exportName
        self.identity = identity
    }

    private var editableText: Binding<String>? {
        if case .editable(let text) = source { return text }
        return nil
    }

    private var mode: Binding<Mode> {
        editableText == nil ? $readingMode : $editingMode
    }

    var body: some View {
        VStack(spacing: 0) {
            if find.isActive, showsFind {
                FindBar(find: find, scopes: findScopes, isFocused: $isFindFieldFocused)
                Divider()
            }
            if let text = editableText {
                editor(text)
            } else if let content {
                viewer(content)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: taskIdentity) {
            await load()
        }
        .onAppear { find.attach(tree) }
        .onHover { inside in
            if inside { FindTarget.shared.current = findTargetID }
        }
        .onDisappear {
            if FindTarget.shared.current == findTargetID { FindTarget.shared.current = nil }
        }
        .onChange(of: findScopes, initial: true) { _, scopes in
            if scopes.count == 1, let scope = scopes.first { find.setScope(scope) }
        }
        .onChange(of: identity) { find.stop() }
    }

    // MARK: Find

    /// The panes displayed are the ones searched.
    private var findScopes: [FindModel.Scope] {
        guard showsTreeControls else { return [.text] }
        switch mode.wrappedValue {
        case .tree: return [.tree]
        case .text: return [.text]
        case .split: return [.text, .tree]
        }
    }

    /// Text to search: the one displayed in the text pane.
    private var searchableText: String {
        if let text = editableText { return text.wrappedValue }
        switch content {
        case .json(_, let text), .text(let text): return text
        default: return ""
        }
    }

    /// Something to search: text or JSON (not an image, binary data or an empty body).
    private var showsFind: Bool {
        if editableText != nil { return true }
        switch content {
        case .json, .text: return true
        default: return false
        }
    }

    private func openFind() {
        find.start()
        isFindFieldFocused = true
    }

    private func textView(_ view: CodeTextView) -> CodeTextView {
        view.findHighlights(find.isActive ? find.textMatches : [], current: find.isActive ? find.textMatchIndex : nil,
                            navigation: find.textNavigation)
            .revealHighlight(mode.wrappedValue == .split ? find.revealedRange : nil, navigation: find.revealNavigation)
    }

    /// In the split view, a double-click on a tree line shows the node in the text.
    private func treeView(split: Bool) -> JSONTreeView {
        JSONTreeView(tree: tree, focusedNode: find.isActive ? find.focusedTreeNode : nil,
                        onDoubleClick: split ? { node in find.revealInText(node) } : nil)
    }

    // MARK: Reading

    @ViewBuilder
    private func viewer(_ content: BodyContent) -> some View {
        switch content {
        case .empty:
            ContentUnavailableView("No Content", systemImage: "doc")
        case .json(_, let text):
            toolbar(isJSON: true)
            Divider()
            switch readingMode {
            case .tree:
                treeView(split: false)
            case .text:
                textView(CodeTextView(text: text))
            case .split:
                HSplitView {
                    textView(CodeTextView(text: text))
                        .frame(minWidth: 200)
                    treeView(split: true)
                        .frame(minWidth: 200)
                }
            }
        case .text(let text):
            toolbar(isJSON: false)
            Divider()
            textView(CodeTextView(text: text, highlightsJSON: false))
        case .image(let imageData):
            toolbar(isJSON: false)
            Divider()
            ImageBodyView(data: imageData)
        case .binary(let byteCount):
            ContentUnavailableView {
                Label("Binary Data", systemImage: "doc.zipper")
            } description: {
                Text(Formatters.byteCount(byteCount))
            } actions: {
                Button("Save…") { save() }
            }
        }
    }

    // MARK: Editing

    @ViewBuilder
    private func editor(_ text: Binding<String>) -> some View {
        toolbar(isJSON: true)
        Divider()
        if editingMode == .text {
            textView(CodeTextView(text: text, errorLine: problem?.line))
        } else if editingMode == .split {
            HSplitView {
                textView(CodeTextView(text: text, errorLine: problem?.line))
                    .frame(minWidth: 200)
                splitTreePane
                    .frame(minWidth: 200)
            }
        } else if case .json = content {
            treeView(split: false)
        } else if let problem {
            ContentUnavailableView {
                Label("Invalid JSON", systemImage: "exclamationmark.triangle")
            } description: {
                Text("\(problem.message.prefix(1).uppercased() + problem.message.dropFirst()), \(problem.location).")
            } actions: {
                Button("Edit the Text") { editingMode = .text }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if content == nil {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView("Empty Body", systemImage: "doc", description: Text("Switch to Text to write it."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Tree side of the split editor: the tree, or why there is none.
    @ViewBuilder
    private var splitTreePane: some View {
        if case .json = content {
            treeView(split: true)
        } else if let problem {
            ContentUnavailableView {
                Label("Invalid JSON", systemImage: "exclamationmark.triangle")
            } description: {
                Text("\(problem.message.prefix(1).uppercased() + problem.message.dropFirst()), \(problem.location).")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView("Empty Body", systemImage: "doc")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Editable text only: tells at a glance whether the text is valid JSON.
    @ViewBuilder
    private var validity: some View {
        if let problem {
            Label("Invalid JSON · \(problem.location)", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .help(problem.message)
        } else if case .json = content {
            Label("Valid JSON", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        } else if case .empty = content {
            Text("Empty")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Toolbar

    private func toolbar(isJSON: Bool) -> some View {
        HStack(spacing: 8) {
            if isJSON {
                Picker("Display", selection: mode) {
                    ForEach(Mode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()

                // Nothing to expand while the text being edited is not valid JSON.
                if mode.wrappedValue != .text, showsTreeControls {
                    Button {
                        tree.expandAll()
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                    }
                    .help("Expand all")
                    .disabled(tree.isFiltering)

                    Button {
                        tree.collapseAll()
                    } label: {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                    }
                    .help("Collapse all")
                    .disabled(tree.isFiltering)
                }
            }

            if showsFind {
                FindButtons(find: find, takesShortcuts: FindTarget.shared.takesShortcuts(findTargetID), open: openFind)
            }

            Spacer(minLength: 0)

            if let text = editableText {
                validity
                    .font(.caption)
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(1)
                if case .json(_, let formatted) = content, editingMode != .tree {
                    Button("Format") { text.wrappedValue = formatted + "\n" }
                        .help("Indent the JSON")
                        .disabled(text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines) == formatted)
                }
                Button("Copy") { Pasteboard.copy(text.wrappedValue) }
                    .help("Copy the whole body")
            } else {
                if let text = content?.text {
                    Button("Copy") { Pasteboard.copy(text) }
                        .help("Copy the whole body")
                }
                Button("Save…") { save() }
                    .help("Save the body to a file")
            }
        }
        // In a form, text fields and pickers would show their labels next to them.
        .labelsHidden()
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var showsTreeControls: Bool {
        guard editableText != nil else { return true }
        if case .json = content { return true }
        return false
    }

    // MARK: Loading

    /// Editable text is parsed again at every change; received bodies only when the body changes.
    private var taskIdentity: String {
        // A hash rather than the text itself: building a string of several megabytes at every change lags.
        if let text = editableText { return "\(identity)\u{0}\(text.wrappedValue.count)\u{0}\(text.wrappedValue.hashValue)" }
        return identity
    }

    private func load() async {
        switch source {
        case .data(let data, let contentType):
            content = nil
            // Parsing a large body takes a while: keep it away from the main thread.
            let decoded = await Task.detached(priority: .userInitiated) {
                BodyContent.decode(data, contentType: contentType)
            }.value
            guard !Task.isCancelled else { return }
            if case .json(let nodes, _) = decoded {
                tree.filter = ""
                tree.load(nodes)
            }
            content = decoded
            find.documentDidChange(text: searchableText)

        case .editable(let binding):
            let text = binding.wrappedValue
            // Wait for a pause in the typing, except for the first display.
            if content != nil {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
            }
            let (decoded, problem) = await Task.detached(priority: .userInitiated) { () -> (BodyContent, JSONSyntax.Problem?) in
                switch JSONSyntax.check(text) {
                case .empty: return (.empty, nil)
                case .valid(let value): return (.json(nodes: JSONNode.flatten(value), text: value.serialized()), nil)
                case .invalid(let problem): return (.text(text), problem)
                }
            }.value
            guard !Task.isCancelled else { return }
            if case .json(let nodes, _) = decoded {
                tree.load(nodes)
            }
            content = decoded
            self.problem = problem
            find.documentDidChange(text: searchableText)
        }
    }

    private func save() {
        if case .data(let data, _) = source {
            BodyText.save(data, name: exportName)
        }
    }
}

private struct ImageBodyView: View {
    let data: Data

    var body: some View {
        if let image = NSImage(data: data) {
            ScrollView([.horizontal, .vertical]) {
                Image(nsImage: image)
                    .padding(12)
            }
            .overlay(alignment: .bottomTrailing) {
                Text("\(Int(image.size.width)) × \(Int(image.size.height))")
                    .font(.caption)
                    .padding(6)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    .padding(8)
            }
        } else {
            ContentUnavailableView("Unreadable Image", systemImage: "photo")
        }
    }
}
