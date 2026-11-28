//
//  MocksView.swift
//  RCProxy Desktop
//

import AppKit
import RCProxyCore
import SwiftUI
import UniformTypeIdentifiers

/// The "Mocks" window: the switch and the configuration file at the top, the rules on the left,
/// the selected one on the right.
struct MocksView: View {

    @Environment(AppModel.self) private var model
    /// The bodies being edited in this window.
    @State private var documents = MockDocumentGroup()

    var body: some View {
        @Bindable var mocks = model.mocks

        VStack(spacing: 0) {
            MocksHeader()
            Divider()
            if let error = mocks.configError {
                ConfigErrorBanner(message: error)
                Divider()
            }

            // Two plain panes rather than a NavigationSplitView: its columns get safe area insets that the
            // form of the editor kept invalidating, until AppKit gave up on the layout and raised an exception.
            HSplitView {
                VStack(spacing: 0) {
                    List(selection: $mocks.selectedRuleID) {
                        ForEach($mocks.rules) { $rule in
                            MockRuleRow(rule: $rule, hasMissingBody: mocks.hasMissingBody(rule))
                                .tag(rule.id)
                                .contextMenu {
                                    Button("Duplicate") { mocks.duplicate(rule.id) }
                                    Button("Delete", role: .destructive) { mocks.remove(rule.id) }
                                }
                        }
                        .onMove { mocks.rules.move(fromOffsets: $0, toOffset: $1) }
                    }
                    .onDeleteCommand {
                        if let id = mocks.selectedRuleID { mocks.remove(id) }
                    }
                    .overlay {
                        if mocks.rules.isEmpty {
                            ContentUnavailableView {
                                Label("No Rule", systemImage: "theatermasks")
                            } description: {
                                Text("Add a rule, or use “Create Mock…” on a request to start from its response.")
                            }
                        }
                    }

                    Divider()
                    HStack(spacing: 2) {
                        Button {
                            mocks.add(MockRule())
                        } label: {
                            Image(systemName: "plus")
                                .frame(width: 22, height: 18)
                        }
                        .help("Add a rule")
                        Button {
                            if let id = mocks.selectedRuleID { mocks.remove(id) }
                        } label: {
                            Image(systemName: "minus")
                                .frame(width: 22, height: 18)
                        }
                        .help("Delete the selected rule")
                        .disabled(mocks.selectedRuleID == nil)
                        Spacer()
                    }
                    .buttonStyle(.borderless)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    Divider()
                    Text("The first enabled rule that matches a request wins. Drag the rules to reorder them.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2, reservesSpace: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                }
                .frame(minWidth: 250, idealWidth: 290, maxWidth: 400, maxHeight: .infinity)

                Group {
                    if let index = mocks.rules.firstIndex(where: { $0.id == mocks.selectedRuleID }) {
                        MockRuleEditor(rule: $mocks.rules[index])
                            .id(mocks.rules[index].id)
                    } else {
                        ContentUnavailableView(
                            "No Rule Selected",
                            systemImage: "theatermasks",
                            description: Text("A rule picks requests by domain or by URL, then modifies them before they are sent, or answers them without sending anything.")
                        )
                    }
                }
                .frame(minWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Mocks")
        .frame(minWidth: 860, minHeight: 560)
        .environment(documents)
        .focusedSceneValue(\.mockDocuments, documents)
        .background(SaveShortcut(documents: documents))
        .background(UnsavedChangesGuard(group: documents, message: "Do you want to save the changes made to the body of the mock?"))
    }
}

// MARK: - Header

/// The switch of the mocks, and the configuration file the rules are read from and saved to.
private struct MocksHeader: View {

    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var mocks = model.mocks

        HStack(spacing: 12) {
            Toggle("Activate mocks", isOn: $mocks.isEnabled)
                .toggleStyle(.switch)
                .help("Off: every request is sent to the server as it is, whatever the rules.")
            Text(status)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 12)

            Label((mocks.configURL.path as NSString).abbreviatingWithTildeInPath, systemImage: "doc.text")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help("The rules are saved to \(mocks.configURL.path)\nEdit this file in any editor: the changes show up here.")

            Menu {
                Button("New Configuration…") { newConfiguration() }
                Button("Open Configuration…") { openConfiguration() }
                Button("Import Rules…") { importRules() }
                Button("Export…") { export() }
                    .disabled(mocks.rules.isEmpty)
                Divider()
                Button("Show in Finder") { showInFinder() }
                Button("Reload") { mocks.reload() }
                if !mocks.usesDefaultConfig {
                    Divider()
                    Button("Use the Default Configuration") { mocks.openDefaultConfig() }
                }
            } label: {
                Label("Configuration", systemImage: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Create or open another configuration file, import or export rules")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var status: String {
        guard model.mocks.isEnabled else { return "Off: requests are sent as they are" }
        let count = model.mocks.activeRules.count
        switch count {
        case 0: return "No active rule"
        case 1: return "1 active rule"
        default: return "\(count) active rules"
        }
    }

    private func newConfiguration() {
        let panel = NSSavePanel()
        panel.title = "New Configuration File"
        panel.message = "An empty configuration file is created, and the rules you add are saved to it."
        panel.nameFieldStringValue = "new-mocks.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.showsHiddenFiles = true
        panel.directoryURL = existingDefaultDirectory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try model.mocks.createConfiguration(at: url)
        } catch {
            FilePanels.alert("The configuration file could not be created.", details: error.localizedDescription)
        }
    }

    /// `~/.rcproxydesktop`, created if needed: where the dialogs about configuration files start.
    private var existingDefaultDirectory: URL {
        let directory = model.mocks.defaultDirectory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func openConfiguration() {
        guard let url = FilePanels.chooseFile(
            title: "Open a Configuration File",
            message: "The rules of this file replace the ones displayed. Changes are then saved to it.",
            directory: existingDefaultDirectory
        ) else { return }
        model.mocks.open(url)
    }

    private func importRules() {
        guard let url = FilePanels.chooseFile(
            title: "Import Rules",
            message: "The rules of this file are added to the current ones, and their bodies are copied to the bodies folder.",
            directory: nil
        ) else { return }
        do {
            let count = try model.mocks.importRules(from: url)
            if count == 0 {
                FilePanels.alert("No rule in this file.", details: url.path)
            }
        } catch {
            FilePanels.alert("This file could not be imported.", details: error.localizedDescription)
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.title = "Export the Rules"
        panel.message = "The configuration file is saved here, with a copy of every body in a “bodies” folder next to it."
        panel.nameFieldStringValue = MockConfigFile.defaultName
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try model.mocks.export(to: url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            FilePanels.alert("The rules could not be exported.", details: error.localizedDescription)
        }
    }

    private func showInFinder() {
        let url = model.mocks.configURL
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            // The file is created with the first rule: show where it will be.
            let folder = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folder)
        }
    }
}

/// Shown when the configuration file cannot be read, typically after a typo made in an editor.
private struct ConfigErrorBanner: View {

    @Environment(AppModel.self) private var model
    let message: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(model.mocks.configURL.lastPathComponent) could not be read. \(message)")
                    .textSelection(.enabled)
                Text("The rules below are the last ones that were read. Changing them here overwrites the file.")
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            Spacer()
            Button("Reload") { model.mocks.reload() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.12))
    }
}

@MainActor
private enum FilePanels {
    static func chooseFile(title: String, message: String, directory: URL?) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = message
        if let directory {
            panel.directoryURL = directory
        }
        panel.showsHiddenFiles = true
        panel.allowedContentTypes = [.json, .plainText]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func alert(_ message: String, details: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = details
        alert.runModal()
    }
}

// MARK: - List

private struct MockRuleRow: View {
    @Binding var rule: MockRule
    let hasMissingBody: Bool

    var body: some View {
        HStack(spacing: 8) {
            Toggle("Enabled", isOn: $rule.isEnabled)
                .labelsHidden()
                .toggleStyle(.checkbox)
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.displayName)
                    .lineLimit(1)
                Text(rule.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .opacity(rule.isEnabled ? 1 : 0.5)
            if hasMissingBody {
                Spacer(minLength: 0)
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help("A body file of this rule was not found")
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Editor

private struct MockRuleEditor: View {
    @Environment(AppModel.self) private var model
    @Binding var rule: MockRule

    var body: some View {
        let logged = model.devices.flatMap { $0.requests.map(\.item) }
        let loggedURLs = logged.map(\.fullURL)
        let pattern = rule.urlPattern
        let ruleID = rule.id

        Form {
            Section {
                TextField("Name", text: $rule.name, prompt: Text(pattern.preview.isEmpty ? "New rule" : pattern.preview))
                Toggle("Enabled", isOn: $rule.isEnabled)
            }

            Section {
                URLPartField(
                    title: "Base URL",
                    text: $rule.baseURL,
                    prompt: "api.example.com, *.example.com",
                    sections: baseSections(LoggedURLs.bases(in: loggedURLs))
                )
                URLPartField(
                    title: "Path",
                    text: $rule.path,
                    prompt: "/v1/home (empty: every path)",
                    sections: [("Logged paths", LoggedURLs.paths(in: loggedURLs, base: rule.baseURL))]
                )
                Picker("Method", selection: $rule.method) {
                    Text("Any").tag("")
                    ForEach(methods, id: \.self) { Text($0).tag($0) }
                }
                LabeledContent("Mocked URL") {
                    Text(pattern.preview.isEmpty ? "Type a base URL" : pattern.preview)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(pattern.preview.isEmpty ? .tertiary : .primary)
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(3)
                }
            } header: {
                Text("Requests")
            } footer: {
                Text(LocalizedStringKey(footer(pattern: pattern, logged: logged)))
            }

            Section {
                Toggle("Mock the response", isOn: $rule.mocksResponse)
                if rule.mocksResponse {
                    TextField("Status", value: $rule.statusCode, format: .number.grouping(.never))
                    LabeledContent("Delay") {
                        HStack(spacing: 4) {
                            TextField("Delay", value: $rule.delayMilliseconds, format: .number.grouping(.never))
                                .labelsHidden()
                                .frame(width: 70)
                            Text("ms")
                        }
                    }
                    MockHeadersField(rule: $rule)
                    MockBodyField(ruleID: rule.id, kind: .response)
                }
            } header: {
                Text("Response")
            } footer: {
                if rule.mocksResponse {
                    Text("The app receives this response. Nothing is sent to the server.")
                }
            }

            Section {
                Toggle("Modify the request", isOn: $rule.modifiesRequest)
                if rule.modifiesRequest {
                    TextField("Send to host", text: $rule.requestHost, prompt: Text("staging.example.com or http://localhost:8080"))
                        .disabled(!rule.requestURL.trimmingCharacters(in: .whitespaces).isEmpty)
                    TextField("Send to URL", text: $rule.requestURL, prompt: Text("Replaces the whole URL"))
                    FullWidthField("Headers") {
                        HeaderFieldsEditor(fields: $rule.requestHeaders, valuePrompt: "Value (empty: remove the header)")
                    }
                    Toggle("Replace the body", isOn: $rule.replacesRequestBody)
                    if rule.replacesRequestBody {
                        MockBodyField(ruleID: rule.id, kind: .request)
                    }
                }
            } header: {
                Text("Request")
            } footer: {
                if rule.modifiesRequest {
                    Text(rule.mocksResponse
                         ? "Not used while the response is mocked: no request is sent."
                         : "“Send to host” keeps the path and the query. Leave a field empty to keep what the app sent.")
                }
            }
        }
        .formStyle(.grouped)
        .autocorrectionDisabled()
        // The body files follow the URL, once it is typed: not at every keystroke.
        .task(id: pattern) {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            model.mocks.relocateBodies(of: ruleID)
        }
        .onDisappear {
            model.mocks.relocateBodies(of: ruleID)
        }
    }

    private func baseSections(_ bases: LoggedURLs.Bases) -> [(String, [String])] {
        [("Logged hosts", bases.hosts), ("Every environment", bases.wildcards)]
    }

    private func footer(pattern: URLPattern, logged: [RequestItem]) -> String {
        var text = "`*` stands for any characters (but `/` in the path), `**` for anything. The query is ignored"
        text += pattern.scheme == nil ? ", and http and https both match." : "."
        if !pattern.isEmpty {
            let count = logged.filter { rule.matches(url: $0.fullURL, method: $0.method) }.count
            text += count == 0 ? " No logged request matches." : " \(count) logged request\(count == 1 ? "" : "s") match\(count == 1 ? "es" : "")."
        }
        return text
    }

    private var methods: [String] {
        let method = rule.method.uppercased()
        return method.isEmpty || RequestDraft.commonMethods.contains(method) ? RequestDraft.commonMethods : [rule.method] + RequestDraft.commonMethods
    }
}

/// A part of the URL of a rule, typed or picked among the logged requests.
private struct URLPartField: View {
    let title: String
    @Binding var text: String
    let prompt: String
    let sections: [(String, [String])]

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField(title, text: $text, prompt: Text(prompt))
                    .labelsHidden()
                    .font(.system(size: 12, design: .monospaced))
                    .multilineTextAlignment(.trailing)
                Menu {
                    ForEach(sections.filter { !$0.1.isEmpty }, id: \.0) { section in
                        Section(section.0) {
                            ForEach(section.1, id: \.self) { value in
                                Button(value) { text = value }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.up.chevron.down")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(sections.allSatisfy { $0.1.isEmpty })
                .help(sections.allSatisfy { $0.1.isEmpty } ? "Nothing logged yet" : "Pick among the logged requests")
            }
        }
    }
}

/// The title of a file of a rule, with where the file is, a button to import another one, and one to show
/// it in Finder.
private struct MockFileRow: View {
    let title: String
    /// `~/.rcproxydesktop/mocks/…`, or empty when the rule has no file yet.
    let displayedPath: String
    let fullPath: String?
    /// The file a first save creates.
    let expectedPath: String
    let canReveal: Bool
    var extraButtons: AnyView? = nil
    let onImport: () -> Void
    let onReveal: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 8)
            Label(displayedPath.isEmpty ? "No file yet" : displayedPath, systemImage: "doc")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.head)
                .help(fullPath ?? "The file is created as soon as you type: \(expectedPath)")
            Button("Import File…", action: onImport)
                .help("Use an existing JSON file: it is copied to \(expectedPath)")
            Button(action: onReveal) {
                Image(systemName: "magnifyingglass")
            }
            .help("Show the file in Finder")
            .disabled(!canReveal)
            if let extraButtons {
                extraButtons
            }
        }
        .controlSize(.small)
    }
}

/// A file of a rule that is not there, or that could not be read.
private struct FileProblemBox<Actions: View>: View {
    let title: String
    let details: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 8) {
            Label(title, systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(.orange)
            Text(details)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
            HStack(spacing: 8) {
                actions
            }
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.orange.opacity(0.4)))
    }
}

/// The headers of the mocked response: shown and edited as a list, kept in a JSON file next to the body
/// (`response-headers.json`), saved as they are typed and read again when edited in another app.
private struct MockHeadersField: View {
    @Environment(AppModel.self) private var model
    @Binding var rule: MockRule

    var body: some View {
        let mocks = model.mocks
        let path = rule.responseHeadersPath
        let url = mocks.bodies.url(for: path)
        let problem = mocks.headerProblem(for: rule.id)
        let expected = mocks.expectedBodyPath(for: rule.id, kind: .responseHeaders)

        VStack(alignment: .leading, spacing: 6) {
            MockFileRow(
                title: "Headers",
                displayedPath: url.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "",
                fullPath: url?.path,
                expectedPath: expected,
                canReveal: url != nil && problem == nil,
                onImport: importFile,
                onReveal: { if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
            )

            if let problem {
                FileProblemBox(
                    title: problem == "File not found" ? "File Not Found" : "Unreadable File",
                    details: "\(url.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? path)\n"
                        + (problem == "File not found" ? "The mock answers without headers until this is fixed." : problem)
                ) {
                    Button("Import File…", action: importFile)
                        .buttonStyle(.borderedProminent)
                    Button(problem == "File not found" ? "Create It" : "Replace It") {
                        do {
                            try mocks.createHeadersFile(for: rule.id)
                        } catch {
                            alert("The file could not be written.", details: error.localizedDescription)
                        }
                    }
                }
            } else {
                HeaderFieldsEditor(fields: $rule.responseHeaders)
            }

            if path.isEmpty {
                Text(rule.urlPattern.isEmpty
                     ? "The headers go to a file in the folder of the URL: type the base URL first."
                     : "Saved to \(expected) as you type.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .multilineTextAlignment(.leading)
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.title = "Import the Headers File"
        panel.message = "A JSON object, a header per member. It is copied to the folder of the URL of the rule; the original is left untouched."
        panel.showsHiddenFiles = true
        panel.allowedContentTypes = [.json, .plainText]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try model.mocks.importHeadersFile(url, for: rule.id)
        } catch {
            alert("This file could not be imported.", details: error.localizedDescription)
        }
    }

    private func alert(_ message: String, details: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = details
        alert.runModal()
    }
}

/// ⌘S in a window showing bodies of mocks: saves them, whatever the menus. Always enabled: large bodies
/// tell they changed only after a pause in the typing, and saving without changes does nothing.
private struct SaveShortcut: View {
    let documents: MockDocumentGroup

    var body: some View {
        Button("Save") { documents.saveAll() }
            .keyboardShortcut("s", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Which body a body window shows.
struct MockBodyTarget: Codable, Hashable {
    let ruleID: MockRule.ID
    let isRequestBody: Bool

    var kind: MockStore.BodyKind { isRequestBody ? .request : .response }
}

/// A body of a rule in a window of its own, to be sized at will. Same file as the editor of the Mocks
/// window: what is typed in one shows up in the other.
struct MockBodyWindow: View {
    @Environment(AppModel.self) private var model
    let target: MockBodyTarget

    @State private var document = MockBodyDocument()
    @State private var documents = MockDocumentGroup()

    var body: some View {
        @Bindable var document = document
        let mocks = model.mocks
        let rule = mocks.rules.first { $0.id == target.ruleID }
        let path = mocks.bodyPath(of: target.ruleID, kind: target.kind)
        let displayedPath = mocks.bodies.url(for: path).map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? ""

        Group {
            if rule == nil {
                ContentUnavailableView("Rule Deleted", systemImage: "theatermasks", description: Text("This rule is not in the configuration anymore."))
            } else {
                switch document.state {
                case .missing:
                    ContentUnavailableView("File Not Found", systemImage: "exclamationmark.triangle", description: Text(displayedPath))
                case .failed(let message):
                    ContentUnavailableView("Unreadable File", systemImage: "exclamationmark.triangle", description: Text(message))
                case .noFile, .loaded:
                    BodyView(text: $document.text, exportName: "body", identity: "\(target.ruleID)-\(target.kind)-window")
                }
            }
        }
        .frame(minWidth: 480, maxWidth: .infinity, minHeight: 320, maxHeight: .infinity)
        .navigationTitle("\(rule?.displayName ?? "Mock") · \(target.isRequestBody ? "Request Body" : "Response Body")")
        .navigationSubtitle(displayedPath)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let error = document.saveError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .help(error)
                }
                Button("Discard Changes") { document.discard() }
                    .disabled(!document.hasChanges)
                Button("Save") { document.save() }
                    .disabled(!document.hasChanges)
                    .help("Save the body (⌘S)")
            }
        }
        .task(id: path) {
            document.attach(to: mocks, ruleID: target.ruleID, kind: target.kind)
            documents.add(document)
            document.load(path)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                document.reloadIfChanged()
            }
        }
        .focusedSceneValue(\.mockDocuments, documents)
        .background(SaveShortcut(documents: documents))
        .background(UnsavedChangesGuard(group: documents, message: "Do you want to save the changes made to this body?"))
    }
}

/// A handle under an editor: drag it to change the height of the editor.
///
/// The form scrolls along, so that the handle stays in sight; with the pointer held at the bottom edge
/// of the form (or of the screen), the editor keeps growing.
private struct HeightGrip: View {
    @Binding var height: Double
    let range: ClosedRange<Double>

    @State private var start: Double?
    @State private var translation: Double = 0
    /// Added while the pointer is held at the bottom edge.
    @State private var autoGrowth: Double = 0
    @State private var autoGrowTask: Task<Void, Never>?
    @State private var anchor = GripAnchor()

    var body: some View {
        Capsule()
            .fill(Color.secondary.opacity(0.5))
            .frame(width: 36, height: 4)
            .frame(maxWidth: .infinity, minHeight: 12)
            .contentShape(Rectangle())
            .background(GripAnchorView(anchor: anchor))
            .onHover { inside in
                if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        if start == nil {
                            start = height
                            autoGrowth = 0
                        }
                        translation = value.translation.height
                        apply()
                        if translation > 0, anchor.isPointerAtBottomEdge {
                            startAutoGrow()
                        } else {
                            stopAutoGrow()
                        }
                    }
                    .onEnded { _ in
                        stopAutoGrow()
                        start = nil
                        autoGrowth = 0
                    }
            )
            .onDisappear { stopAutoGrow() }
            .help("Drag to resize the editor")
    }

    private func apply() {
        guard let start else { return }
        height = min(max(start + translation + autoGrowth, range.lowerBound), range.upperBound)
        // Once the new height is laid out.
        DispatchQueue.main.async { anchor.reveal() }
    }

    private func startAutoGrow() {
        guard autoGrowTask == nil else { return }
        autoGrowTask = Task { @MainActor in
            while !Task.isCancelled, height < range.upperBound {
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled, anchor.isPointerAtBottomEdge else { break }
                autoGrowth += 12
                apply()
            }
            autoGrowTask = nil
        }
    }

    private func stopAutoGrow() {
        autoGrowTask?.cancel()
        autoGrowTask = nil
    }
}

/// Where the handle is in AppKit terms: its scroll view, and the pointer.
@MainActor
private final class GripAnchor {
    weak var view: NSView?

    /// The pointer is at (or below) the bottom edge of the scroll view holding the handle. A window at the
    /// bottom of the screen counts: the pointer cannot go further down.
    var isPointerAtBottomEdge: Bool {
        guard let view, let scrollView = view.enclosingScrollView, let window = scrollView.window else { return false }
        let frame = window.convertToScreen(scrollView.convert(scrollView.bounds, to: nil))
        return NSEvent.mouseLocation.y <= frame.minY + 28
    }

    /// Scrolls the handle into sight, when it went below the visible part of the scroll view.
    func reveal() {
        guard let view, let scrollView = view.enclosingScrollView else { return }
        let clip = scrollView.contentView
        let handle = view.convert(view.bounds, to: clip)
        var origin = clip.bounds.origin
        if clip.isFlipped {
            let overflow = handle.maxY + 8 - clip.bounds.maxY
            guard overflow > 0 else { return }
            origin.y += overflow
        } else {
            let overflow = clip.bounds.minY - (handle.minY - 8)
            guard overflow > 0 else { return }
            origin.y -= overflow
        }
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
    }
}

private struct GripAnchorView: NSViewRepresentable {
    let anchor: GripAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        anchor.view = nsView
    }
}

/// The body of a rule: a JSON file, shown with the same view as the bodies of the requests, editable.
///
/// The file is in the folder of the URL of the rule, in the mocks folder next to the configuration file:
/// either a copy of a file imported by the user, or a file created as soon as something is typed.
/// Either way, what is typed is saved as it goes.
private struct MockBodyField: View {

    @Environment(AppModel.self) private var model
    let ruleID: MockRule.ID
    let kind: MockStore.BodyKind

    @Environment(\.openWindow) private var openWindow
    @Environment(MockDocumentGroup.self) private var documents
    @State private var document = MockBodyDocument()
    /// The height of the editor, changed with the handle under it.
    @AppStorage("mocks.bodyEditorHeight") private var editorHeight: Double = 340

    private var path: String {
        model.mocks.bodyPath(of: ruleID, kind: kind)
    }

    var body: some View {
        @Bindable var document = document
        let path = path

        VStack(alignment: .leading, spacing: 6) {
            MockFileRow(
                title: "Body",
                displayedPath: path.isEmpty ? "" : displayedPath,
                fullPath: model.mocks.bodies.url(for: path)?.path,
                expectedPath: expectedPath,
                canReveal: document.state == .loaded,
                extraButtons: AnyView(HStack(spacing: 8) {
                    Button {
                        // The window reads the file: what was typed here goes to it first.
                        document.save()
                        openWindow(id: "mock-body", value: MockBodyTarget(ruleID: ruleID, isRequestBody: kind == .request))
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                    }
                    .help("Open the body in a window of its own")
                    .disabled(document.state != .loaded && document.state != .noFile)
                    Button("Save") { document.save() }
                        .disabled(!document.hasChanges)
                        .help("Save the body (⌘S)")
                }),
                onImport: importFile,
                onReveal: {
                    if let url = model.mocks.bodies.url(for: path) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
            )

            switch document.state {
            case .missing:
                problem(
                    title: "File Not Found",
                    details: "\(displayedPath)\nThe mock answers with an empty body until this is fixed."
                ) {
                    Button("Import File…") { importFile() }
                        .buttonStyle(.borderedProminent)
                    Button("Create It") { document.createMissingFile() }
                }
            case .failed(let message):
                problem(title: "Unreadable File", details: message) {
                    Button("Import File…") { importFile() }
                }
            case .noFile, .loaded:
                BodyView(text: $document.text, exportName: "body", identity: "\(ruleID)-\(kind)")
                    .frame(height: editorHeight)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
                HeightGrip(height: $editorHeight, range: 160...6000)
            }

            if let error = document.saveError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            } else if document.hasChanges {
                Text("Not saved yet: Save (⌘S) writes the file.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if document.state == .noFile {
                Text(hasURL
                     ? "Saving (⌘S) creates \(expectedPath)."
                     : "The file goes to the folder of the URL: type the base URL first.")
                    .textSelection(.enabled)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .multilineTextAlignment(.leading)
        .task(id: BodyLocation(path: path, base: model.mocks.bodies.baseDirectory)) {
            document.attach(to: model.mocks, ruleID: ruleID, kind: kind)
            document.load(path)
            // The file may be edited in another app while it is displayed here.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                document.reloadIfChanged()
            }
        }
        .onAppear {
            documents.add(document)
        }
        .onDisappear {
            // Another rule selected: what was typed for this one is kept, rather than lost.
            document.save()
            documents.remove(document)
        }
    }

    private struct BodyLocation: Equatable {
        let path: String
        let base: URL
    }

    private func problem(title: String, details: String, @ViewBuilder actions: () -> some View) -> some View {
        FileProblemBox(title: title, details: details) { actions() }
    }

    /// `~/.rcproxydesktop/bodies/home.json`
    private var displayedPath: String {
        guard let url = model.mocks.bodies.url(for: path) else { return path }
        return (url.path as NSString).abbreviatingWithTildeInPath
    }

    private var hasURL: Bool {
        model.mocks.rules.first { $0.id == ruleID }.map { !$0.urlPattern.isEmpty } ?? false
    }

    /// `~/.rcproxydesktop/mocks/api.example.com/v1/home/response-body.json`
    private var expectedPath: String {
        model.mocks.expectedBodyPath(for: ruleID, kind: kind)
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.title = "Import the Body File"
        panel.message = "The file is copied to the folder of the URL of the rule: the mock answers with the copy, and the original is left untouched."
        panel.showsHiddenFiles = true
        panel.allowedContentTypes = [.json, .plainText]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // The imported file replaces what was typed.
        document.discard()
        do {
            try model.mocks.importBodyFile(url, for: ruleID, kind: kind)
        } catch {
            let alert = NSAlert()
            alert.messageText = "This file could not be imported."
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
}

/// A form row whose content takes the whole width, under its title: tables and editors need the room.
private struct FullWidthField<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .multilineTextAlignment(.leading)
    }
}
