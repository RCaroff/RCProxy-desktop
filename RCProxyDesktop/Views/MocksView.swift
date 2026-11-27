//
//  MocksView.swift
//  RCProxy Desktop
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The "Mocks" window: the switch and the configuration file at the top, the rules on the left,
/// the selected one on the right.
struct MocksView: View {

    @Environment(AppModel.self) private var model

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
        .toolbar {
            ToolbarItem {
                Button {
                    mocks.add(MockRule())
                } label: {
                    Label("Add Rule", systemImage: "plus")
                }
                .help("Add a rule")
            }
        }
        .navigationTitle("Mocks")
        .frame(minWidth: 860, minHeight: 560)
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
    @Binding var rule: MockRule

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $rule.name, prompt: Text(rule.pattern.isEmpty ? "New rule" : rule.pattern))
                Toggle("Enabled", isOn: $rule.isEnabled)
            }

            Section("Requests") {
                Picker("Match", selection: $rule.matchKind) {
                    ForEach(MockRule.MatchKind.allCases) { Text($0.title).tag($0) }
                }
                TextField(rule.matchKind == .domain ? "Domain" : "URL", text: $rule.pattern, prompt: Text(rule.matchKind.placeholder))
                    .font(.system(size: 12, design: .monospaced))
                    .autocorrectionDisabled()
                Picker("Method", selection: $rule.method) {
                    Text("Any").tag("")
                    ForEach(methods, id: \.self) { Text($0).tag($0) }
                }
                if rule.matchKind == .domain {
                    Text("Subdomains match too: `example.com` also covers `api.example.com`.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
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
                    FullWidthField("Headers") {
                        HeaderFieldsEditor(fields: $rule.responseHeaders)
                    }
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
    }

    private var methods: [String] {
        let method = rule.method.uppercased()
        return method.isEmpty || RequestDraft.commonMethods.contains(method) ? RequestDraft.commonMethods : [rule.method] + RequestDraft.commonMethods
    }
}

/// The body of a rule: a JSON file, shown with the same view as the bodies of the requests, editable.
///
/// The file is in the bodies folder, next to the configuration file: either a copy of a file imported by
/// the user, or a file created as soon as something is typed. Either way, what is typed is saved as it goes.
private struct MockBodyField: View {

    @Environment(AppModel.self) private var model
    let ruleID: MockRule.ID
    let kind: MockStore.BodyKind

    @State private var document = MockBodyDocument()

    private var path: String {
        model.mocks.bodyPath(of: ruleID, kind: kind)
    }

    var body: some View {
        @Bindable var document = document
        let path = path

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Body")
                Spacer(minLength: 8)
                Label(path.isEmpty ? "No file yet" : displayedPath, systemImage: "doc")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .help(model.mocks.bodies.url(for: path)?.path ?? "The file is created in the bodies folder as soon as you type.")
                Button("Import File…") { importFile() }
                    .help("Use an existing JSON file as the body: it is copied to the bodies folder")
                Button {
                    if let url = model.mocks.bodies.url(for: path) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .help("Show the file in Finder")
                .disabled(document.state != .loaded)
            }
            .controlSize(.small)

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
                    .frame(height: 340)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
            }

            if let error = document.saveError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            } else if document.state == .noFile {
                Text("A JSON file is created in \(bodiesFolderName) as soon as you type, and saved as you go.")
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
        .onDisappear {
            document.flush()
        }
    }

    private struct BodyLocation: Equatable {
        let path: String
        let base: URL
    }

    private func problem(title: String, details: String, @ViewBuilder actions: () -> some View) -> some View {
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
                actions()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.orange.opacity(0.4)))
    }

    /// `~/.rcproxydesktop/bodies/home.json`
    private var displayedPath: String {
        guard let url = model.mocks.bodies.url(for: path) else { return path }
        return (url.path as NSString).abbreviatingWithTildeInPath
    }

    /// `~/.rcproxydesktop/bodies`
    private var bodiesFolderName: String {
        (model.mocks.bodiesDirectory.path as NSString).abbreviatingWithTildeInPath
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.title = "Import the Body File"
        panel.message = "The file is copied to \(bodiesFolderName): the mock answers with the copy, and the original is left untouched."
        panel.showsHiddenFiles = true
        panel.allowedContentTypes = [.json, .plainText]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        document.flush()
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
