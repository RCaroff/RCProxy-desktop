//
//  MockStore.swift
//  RCProxy Desktop
//

import AppKit
import Foundation
import Observation
import RCProxyCore

extension MockRule {
    /// Where a file of the rule is, as written in the configuration.
    func filePath(_ kind: MockStore.BodyKind) -> String {
        switch kind {
        case .response: return responseBodyPath
        case .request: return requestBodyPath
        case .responseHeaders: return responseHeadersPath
        }
    }

    mutating func setFilePath(_ path: String, for kind: MockStore.BodyKind) {
        switch kind {
        case .response: responseBodyPath = path
        case .request: requestBodyPath = path
        case .responseHeaders: responseHeadersPath = path
        }
    }

    var filePaths: [String] {
        MockStore.BodyKind.allCases.map(filePath)
    }
}

/// Finds the body files of the rules. A plain value, so that requests can be answered away from the main actor.
struct MockBodyResolver: Sendable, Equatable {
    /// The folder of the configuration file: relative paths start from it.
    let baseDirectory: URL

    /// The file a path of the configuration points at. `nil` for an empty path.
    func url(for path: String) -> URL? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("~") {
            return URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath).standardizedFileURL
        }
        if trimmed.hasPrefix("/") {
            return URL(fileURLWithPath: trimmed).standardizedFileURL
        }
        return baseDirectory.appendingPathComponent(trimmed).standardizedFileURL
    }

    /// The content of a body file. `nil` when the file cannot be read.
    func data(at path: String) -> Data? {
        url(for: path).flatMap { try? Data(contentsOf: $0) }
    }

    func fileExists(at path: String) -> Bool {
        guard let url = url(for: path) else { return false }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    /// How to write the location of a file in the configuration: relative when the file is next to
    /// the configuration (so that both can be moved or shared together), from the home folder otherwise.
    func path(for url: URL) -> String {
        let file = url.standardizedFileURL.path
        let base = baseDirectory.standardizedFileURL.path
        if file.hasPrefix(base + "/") {
            return String(file.dropFirst(base.count + 1))
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        if file.hasPrefix(home + "/") {
            return "~/" + file.dropFirst(home.count + 1)
        }
        return file
    }
}

/// The rules. They live in a JSON configuration file, saved at every change and read again whenever
/// it is edited outside of the app; their bodies live in JSON files, in a `mocks` folder next to it,
/// in folders that follow the URL of the rule:
///
///     ~/.rcproxydesktop/mocks/api.example.com/v1/home/response-body.json
///     ~/.rcproxydesktop/mocks/*.example.com/v1/home/request-body.json
///
/// By default everything is in `~/.rcproxydesktop`: the configuration files, the bodies created by the
/// app, and the copies of the bodies that were imported. When the URL of a rule changes, its files move.
@MainActor
@Observable
final class MockStore {

    /// The files of a rule: its bodies, and the headers of its response.
    enum BodyKind: Sendable, CaseIterable {
        case response, request, responseHeaders
    }

    var rules: [MockRule] = [] {
        didSet {
            if rules != oldValue, !isLoading {
                writeHeaderFiles()
                save()
            }
        }
    }
    /// Turns every rule off at once, without losing which ones were enabled.
    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Key.enabled) }
    }
    var selectedRuleID: MockRule.ID?

    /// The configuration file in use.
    private(set) var configURL: URL
    /// Why the configuration file could not be read or written, when that happens.
    private(set) var configError: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let defaultConfigURL: URL
    /// The real app remembers the file in use and moves deleted bodies to the Trash; tests do neither.
    @ObservationIgnored private let isIsolated: Bool
    @ObservationIgnored private var isLoading = false
    /// The configuration file as it was last read or written here.
    @ObservationIgnored private var lastSignature: FileSignature?
    @ObservationIgnored private var watcher: Timer?
    /// Why a headers file could not be read, by rule.
    private var headerProblems: [MockRule.ID: String] = [:]
    /// The headers files as they were last read or written here, by path.
    @ObservationIgnored private var headerSignatures: [String: FileSignature] = [:]

    private enum Key {
        static let enabled = "mocks.enabled"
        static let configPath = "mocks.configPath"
        static let legacyRules = "mocks.rules"
    }

    /// - parameter directory: Where the configuration lives. `nil`: the folder of the app.
    init(defaults: UserDefaults = .standard, directory: URL? = nil) {
        self.defaults = defaults
        isEnabled = defaults.object(forKey: Key.enabled) as? Bool ?? true

        let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        isIsolated = directory != nil || isTesting
        let folder: URL
        if let directory {
            folder = directory
        } else if isTesting {
            // Unit tests are hosted by the app: they must never touch the real rules.
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("RCProxyDesktopTests-mocks-\(UUID().uuidString)")
        } else {
            folder = Self.applicationDirectory
            Self.moveConfiguration(from: Self.previousApplicationDirectory, to: folder)
        }
        defaultConfigURL = folder.appendingPathComponent(MockConfigFile.defaultName)

        if !isIsolated, let stored = defaults.string(forKey: Key.configPath), !stored.isEmpty {
            configURL = URL(fileURLWithPath: (stored as NSString).expandingTildeInPath)
        } else {
            configURL = defaultConfigURL
        }

        migrateLegacyRules()
        load()

        if !isTesting {
            // Picks up the edits made to the file in another app. Cheap: only its date and size are read.
            watcher = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in self?.reloadIfChanged() }
            }
        }
    }

    /// `~/.rcproxydesktop`: where the configuration files and the body files are kept by default.
    static var applicationDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".rcproxydesktop", isDirectory: true)
    }

    /// Where they were kept before: `~/Library/Application Support/RCProxy Desktop/Mocks`.
    private static var previousApplicationDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("RCProxy Desktop/Mocks", isDirectory: true)
    }

    /// Moves a configuration and its bodies to a folder that has none yet. Paths in the configuration
    /// are relative to it, so they keep working.
    static func moveConfiguration(from previous: URL, to folder: URL) {
        let files = FileManager.default
        let name = MockConfigFile.defaultName
        guard files.fileExists(atPath: previous.appendingPathComponent(name).path),
              !files.fileExists(atPath: folder.appendingPathComponent(name).path),
              !files.fileExists(atPath: folder.appendingPathComponent("bodies").path),
              !files.fileExists(atPath: folder.appendingPathComponent("mocks").path) else { return }
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try files.moveItem(at: previous.appendingPathComponent(name), to: folder.appendingPathComponent(name))
            if files.fileExists(atPath: previous.appendingPathComponent("bodies").path) {
                try files.moveItem(at: previous.appendingPathComponent("bodies"), to: folder.appendingPathComponent("bodies"))
            }
            // The previous folder goes away once it is empty, and the one that contained it too.
            for directory in [previous, previous.deletingLastPathComponent()] {
                guard let content = try? files.contentsOfDirectory(atPath: directory.path),
                      content.allSatisfy({ $0 == ".DS_Store" }) else { break }
                try files.removeItem(at: directory)
            }
        } catch {
            // Nothing lost: whatever could not be moved is still in the previous folder.
        }
    }

    /// The folder of the default configuration: where file dialogs start.
    var defaultDirectory: URL {
        defaultConfigURL.deletingLastPathComponent()
    }

    // MARK: Derived state

    /// The rules that apply right now, in priority order.
    var activeRules: [MockRule] {
        isEnabled ? rules.filter { $0.isEnabled && $0.hasEffect } : []
    }

    var bodies: MockBodyResolver {
        MockBodyResolver(baseDirectory: configURL.deletingLastPathComponent())
    }

    /// Where the body files created or imported by the app go, next to the configuration file.
    var mocksDirectory: URL {
        configURL.deletingLastPathComponent().appendingPathComponent("mocks", isDirectory: true)
    }

    /// Where they went before they followed the URLs. Their files are moved to `mocksDirectory`.
    private var legacyBodiesDirectory: URL {
        configURL.deletingLastPathComponent().appendingPathComponent("bodies", isDirectory: true)
    }

    /// Posted before body files move: what is being typed has to be written to them first.
    static let bodiesWillMove = Notification.Name("MockStore.bodiesWillMove")

    var usesDefaultConfig: Bool {
        configURL.standardizedFileURL == defaultConfigURL.standardizedFileURL
    }

    /// `true` when a rule points at a body file that is not there.
    func hasMissingBody(_ rule: MockRule) -> Bool {
        let resolver = bodies
        if rule.mocksResponse, !rule.responseBodyPath.isEmpty, !resolver.fileExists(at: rule.responseBodyPath) { return true }
        if rule.modifiesRequest, rule.replacesRequestBody, !rule.requestBodyPath.isEmpty, !resolver.fileExists(at: rule.requestBodyPath) { return true }
        if rule.mocksResponse, headerProblems[rule.id] != nil { return true }
        return false
    }

    // MARK: Rules

    func add(_ rule: MockRule) {
        rules.append(rule)
        selectedRuleID = rule.id
    }

    /// Adds a mock answering what a request received: its body goes to a new file.
    func addMock(from item: RequestItem) {
        let rule = MockRule(mocking: item)
        add(rule)
        guard let data = item.responseBodyData, !data.isEmpty else { return }
        let text: String
        if let value = try? JSONValue(data: data) {
            text = value.serialized() + "\n"
        } else if let string = String(data: data, encoding: .utf8) {
            text = string
        } else {
            return
        }
        _ = try? createBodyFile(for: rule.id, kind: .response, text: text)
    }

    func remove(_ id: MockRule.ID) {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
        let removed = rules.remove(at: index)
        if selectedRuleID == id {
            selectedRuleID = rules.indices.contains(index) ? rules[index].id : rules.last?.id
        }
        // The files of the mocks folder used by this rule go with it, unless another rule uses them.
        headerProblems[removed.id] = nil
        for path in removed.filePaths where !path.isEmpty {
            guard let url = bodies.url(for: path), isManaged(url), !isReferenced(path),
                  !isUsedByAnotherConfiguration(url) else { continue }
            if isIsolated {
                try? FileManager.default.removeItem(at: url)
            } else {
                try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
            }
            removeEmptyFolders(from: url.deletingLastPathComponent())
        }
    }

    func duplicate(_ id: MockRule.ID) {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
        var copy = rules[index]
        copy.id = UUID()
        copy.name = copy.displayName + " copy"
        // Bodies created by the app are duplicated too: editing the copy must not change the original.
        // Same URL, same folder: the copy gets `response-body-2.json`.
        copy.responseBodyPath = duplicatedBody(of: copy, kind: .response)
        copy.requestBodyPath = duplicatedBody(of: copy, kind: .request)
        copy.responseHeadersPath = duplicatedBody(of: copy, kind: .responseHeaders)
        rules.insert(copy, at: index + 1)
        selectedRuleID = copy.id
    }

    private func duplicatedBody(of rule: MockRule, kind: BodyKind) -> String {
        let path = rule.filePath(kind)
        guard let source = bodies.url(for: path), isManaged(source), let data = try? Data(contentsOf: source) else { return path }
        let destination = freeBodyURL(for: rule, kind: kind)
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: destination, options: .atomic)
            return bodies.path(for: destination)
        } catch {
            return path
        }
    }

    // MARK: Bodies

    func bodyPath(of ruleID: MockRule.ID, kind: BodyKind) -> String {
        guard let rule = rules.first(where: { $0.id == ruleID }) else { return "" }
        return rule.filePath(kind)
    }

    func setBodyPath(_ path: String, for ruleID: MockRule.ID, kind: BodyKind) {
        guard let index = rules.firstIndex(where: { $0.id == ruleID }) else { return }
        rules[index].setFilePath(path, for: kind)
    }

    /// Uses an existing file as the body of a rule. The file is copied to the folder of the URL of the
    /// rule, so that everything the rules need stays together; the original is left untouched.
    /// A file of the configuration folder that the app does not manage is used where it is.
    func importBodyFile(_ url: URL, for ruleID: MockRule.ID, kind: BodyKind) throws {
        guard let rule = rules.first(where: { $0.id == ruleID }) else { throw CocoaError(.fileNoSuchFile) }
        let source = url.standardizedFileURL
        let configDirectory = configURL.deletingLastPathComponent().standardizedFileURL.path
        if source.path.hasPrefix(configDirectory + "/"), !isManaged(source) {
            setBodyPath(bodies.path(for: source), for: ruleID, kind: kind)
            return
        }
        let data = try Data(contentsOf: source)

        // The file the rule already has gets the new content, when it is its own and where it belongs.
        let destination: URL
        if let current = bodies.url(for: bodyPath(of: ruleID, kind: kind)), current != source,
           isWellPlaced(current, rule: rule, kind: kind), !isReferenced(current, byOtherThan: ruleID) {
            destination = current
        } else {
            destination = freeBodyURL(for: rule, kind: kind)
        }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destination, options: .atomic)
        setBodyPath(bodies.path(for: destination), for: ruleID, kind: kind)
    }

    /// Creates the body file of a rule, in the folder of its URL, and points the rule at it. Returns its path.
    @discardableResult
    func createBodyFile(for ruleID: MockRule.ID, kind: BodyKind, text: String) throws -> String {
        guard let rule = rules.first(where: { $0.id == ruleID }) else { throw CocoaError(.fileNoSuchFile) }
        let url = freeBodyURL(for: rule, kind: kind)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
        let path = bodies.path(for: url)
        setBodyPath(path, for: ruleID, kind: kind)
        return path
    }

    static func fileName(for kind: BodyKind) -> String {
        switch kind {
        case .response: return "response-body.json"
        case .request: return "request-body.json"
        case .responseHeaders: return "response-headers.json"
        }
    }

    /// Where a body of a rule belongs: `mocks/api.example.com/v1/home/response-body.json`.
    func conventionalBodyURL(for rule: MockRule, kind: BodyKind) -> URL {
        Self.conventionalURL(for: rule, kind: kind, in: mocksDirectory)
    }

    private static func conventionalURL(for rule: MockRule, kind: BodyKind, in mocks: URL) -> URL {
        var url = mocks
        for component in rule.urlPattern.folderComponents {
            url.appendPathComponent(component, isDirectory: true)
        }
        return url.appendingPathComponent(fileName(for: kind))
    }

    /// The file a new body of a rule gets: `response-body.json`, or `response-body-2.json`… when
    /// another rule of the same URL already has it.
    func freeBodyURL(for rule: MockRule, kind: BodyKind) -> URL {
        Self.freeURL(after: conventionalBodyURL(for: rule, kind: kind)) { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static func freeURL(after first: URL, isTaken: (URL) -> Bool) -> URL {
        let folder = first.deletingLastPathComponent()
        let stem = first.deletingPathExtension().lastPathComponent
        var candidate = first
        var number = 2
        while isTaken(candidate) {
            candidate = folder.appendingPathComponent("\(stem)-\(number).json")
            number += 1
        }
        return candidate
    }

    /// In the folder of the URL of the rule, under its name: `response-body.json`, `response-body-2.json`…
    private func isWellPlaced(_ url: URL, rule: MockRule, kind: BodyKind) -> Bool {
        let first = conventionalBodyURL(for: rule, kind: kind)
        guard url.pathExtension == "json",
              url.deletingLastPathComponent().standardizedFileURL.path == first.deletingLastPathComponent().standardizedFileURL.path else {
            return false
        }
        let stem = first.deletingPathExtension().lastPathComponent
        let name = url.deletingPathExtension().lastPathComponent
        return name == stem || (name.hasPrefix(stem + "-") && Int(name.dropFirst(stem.count + 1)) != nil)
    }

    /// Moves the body files of a rule to the folder of its URL, when the URL changed. Called once the
    /// URL is typed, not at every keystroke. Files the app does not manage are left where they are.
    func relocateBodies(of ruleID: MockRule.ID) {
        guard let current = rules.first(where: { $0.id == ruleID }),
              BodyKind.allCases.contains(where: { needsMove(current, kind: $0) }) else { return }
        // What is being typed goes to the files before they move.
        NotificationCenter.default.post(name: Self.bodiesWillMove, object: self)
        guard let index = rules.firstIndex(where: { $0.id == ruleID }) else { return }
        var rule = rules[index]
        let files = FileManager.default
        for kind in BodyKind.allCases where needsMove(rule, kind: kind) {
            let path = rule.filePath(kind)
            guard let source = bodies.url(for: path) else { continue }
            let destination = freeBodyURL(for: rule, kind: kind)
            do {
                try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                // A file shared with another rule stays for it: this rule gets a copy.
                if isReferenced(source, byOtherThan: ruleID) || isUsedByAnotherConfiguration(source) {
                    try files.copyItem(at: source, to: destination)
                } else {
                    try files.moveItem(at: source, to: destination)
                    removeEmptyFolders(from: source.deletingLastPathComponent())
                }
            } catch {
                continue
            }
            let newPath = bodies.path(for: destination)
            rule.setFilePath(newPath, for: kind)
        }
        if let index = rules.firstIndex(where: { $0.id == ruleID }) {
            rules[index] = rule
        }
    }

    /// Moves the files of every rule that are not where their URL says.
    func relocateAllBodies() {
        for id in rules.map(\.id) {
            relocateBodies(of: id)
        }
    }

    private func needsMove(_ rule: MockRule, kind: BodyKind) -> Bool {
        let path = rule.filePath(kind)
        guard let url = bodies.url(for: path), isManaged(url), FileManager.default.fileExists(atPath: url.path) else { return false }
        return !isWellPlaced(url, rule: rule, kind: kind)
    }

    /// Removes the folders left empty in the mocks folder (never the mocks folder itself).
    private func removeEmptyFolders(from folder: URL) {
        let files = FileManager.default
        let mocks = mocksDirectory.standardizedFileURL.path
        let legacy = legacyBodiesDirectory.standardizedFileURL.path
        var folder = folder.standardizedFileURL
        while folder.path.hasPrefix(mocks + "/") || folder.path.hasPrefix(legacy + "/") || folder.path == legacy,
              let content = try? files.contentsOfDirectory(atPath: folder.path),
              content.allSatisfy({ $0 == ".DS_Store" }) {
            try? files.removeItem(at: folder)
            folder = folder.deletingLastPathComponent().standardizedFileURL
        }
    }

    /// The file a body typed for a rule would be written to, for display.
    func expectedBodyPath(for ruleID: MockRule.ID, kind: BodyKind) -> String {
        guard let rule = rules.first(where: { $0.id == ruleID }) else { return "" }
        return (freeBodyURL(for: rule, kind: kind).path as NSString).abbreviatingWithTildeInPath
    }

    /// Created or imported by the app: in the mocks folder of the configuration (or in its bodies
    /// folder, where they went before).
    private func isManaged(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return [mocksDirectory, legacyBodiesDirectory].contains { path.hasPrefix($0.standardizedFileURL.path + "/") }
    }

    private func isReferenced(_ url: URL, byOtherThan ruleID: MockRule.ID) -> Bool {
        let url = url.standardizedFileURL
        return rules.contains { rule in
            rule.id != ruleID && rule.filePaths.contains { bodies.url(for: $0) == url }
        }
    }

    private func isReferenced(_ path: String) -> Bool {
        guard let url = bodies.url(for: path) else { return false }
        return rules.contains { rule in
            rule.filePaths.contains { bodies.url(for: $0) == url }
        }
    }

    /// The configuration files of a folder share its bodies folder: a body used by the rules of
    /// another one must be kept.
    private func isUsedByAnotherConfiguration(_ url: URL) -> Bool {
        let directory = configURL.deletingLastPathComponent()
        let resolver = bodies
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension.lowercased() == "json" && file.lastPathComponent != configURL.lastPathComponent {
            guard let data = try? Data(contentsOf: file), let others = try? MockConfigFile.decode(data) else { continue }
            let isUsed = others.contains { rule in
                rule.filePaths.contains { resolver.url(for: $0) == url }
            }
            if isUsed { return true }
        }
        return false
    }

    // MARK: Headers files

    /// Why the headers file of a rule could not be read (missing, or not a JSON object), by rule.
    func headerProblem(for ruleID: MockRule.ID) -> String? {
        headerProblems[ruleID]
    }

    /// Gives a headers file to the rules that mock a response and have a URL, then writes the headers
    /// that changed. Called before the configuration file is saved.
    private func writeHeaderFiles() {
        let wasLoading = isLoading
        isLoading = true
        for index in rules.indices where rules[index].mocksResponse && rules[index].responseHeadersPath.isEmpty
            && !rules[index].urlPattern.isEmpty {
            rules[index].responseHeadersPath = bodies.path(for: freeBodyURL(for: rules[index], kind: .responseHeaders))
        }
        isLoading = wasLoading

        for index in rules.indices where !rules[index].responseHeadersPath.isEmpty {
            guard let url = bodies.url(for: rules[index].responseHeadersPath) else { continue }
            let key = url.standardizedFileURL.path
            // A file this store never read (imported, copied, moved, or written by hand): it is the
            // source of the headers, not the other way round.
            if headerSignatures[key] == nil, FileManager.default.fileExists(atPath: url.path) {
                isLoading = true
                headerSignatures[key] = FileSignature(url)
                do {
                    rules[index].responseHeaders = try MockConfigFile.decodeHeadersFile(try Data(contentsOf: url))
                    headerProblems[rules[index].id] = nil
                } catch {
                    headerProblems[rules[index].id] = error.localizedDescription
                }
                isLoading = wasLoading
                continue
            }
            let rule = rules[index]
            let content = MockConfigFile.headersFileContent(rule.responseHeaders)
            // A file that could not be read is left alone, until headers are typed for it.
            if headerProblems[rule.id] != nil, rule.responseHeaders.dictionary.isEmpty { continue }
            // The same headers, maybe formatted another way: the file stays as it is.
            if let data = try? Data(contentsOf: url), let onDisk = try? MockConfigFile.decodeHeadersFile(data),
               MockConfigFile.headersFileContent(onDisk) == content {
                headerSignatures[url.standardizedFileURL.path] = FileSignature(url)
                continue
            }
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(content.utf8).write(to: url, options: .atomic)
                headerSignatures[url.standardizedFileURL.path] = FileSignature(url)
                headerProblems[rule.id] = nil
            } catch {
                headerProblems[rule.id] = "Could not save: \(error.localizedDescription)"
            }
        }
    }

    /// Reads the headers files of the rules. `changedOnly`: only those edited outside of the app since.
    private func readHeaderFiles(changedOnly: Bool) {
        let wasLoading = isLoading
        isLoading = true
        defer { isLoading = wasLoading }
        for index in rules.indices {
            let id = rules[index].id
            guard let url = bodies.url(for: rules[index].responseHeadersPath) else {
                headerProblems[id] = nil
                continue
            }
            let key = url.standardizedFileURL.path
            let signature = FileSignature(url)
            if changedOnly, signature == headerSignatures[key], signature != nil || headerProblems[id] != nil { continue }
            headerSignatures[key] = signature
            guard signature != nil else {
                rules[index].responseHeaders = []
                headerProblems[id] = "File not found"
                continue
            }
            do {
                rules[index].responseHeaders = try MockConfigFile.decodeHeadersFile(try Data(contentsOf: url))
                headerProblems[id] = nil
            } catch {
                headerProblems[id] = error.localizedDescription
            }
        }
    }

    /// Uses an existing JSON file as the headers of the response of a rule: it is copied to the folder of
    /// the URL of the rule, the original is left untouched.
    func importHeadersFile(_ url: URL, for ruleID: MockRule.ID) throws {
        guard let index = rules.firstIndex(where: { $0.id == ruleID }) else { throw CocoaError(.fileNoSuchFile) }
        let data = try Data(contentsOf: url)
        let headers = try MockConfigFile.decodeHeadersFile(data)
        let rule = rules[index]
        let destination: URL
        if let current = bodies.url(for: rule.responseHeadersPath), current != url.standardizedFileURL,
           isWellPlaced(current, rule: rule, kind: .responseHeaders), !isReferenced(current, byOtherThan: ruleID) {
            destination = current
        } else {
            destination = freeBodyURL(for: rule, kind: .responseHeaders)
        }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destination, options: .atomic)
        headerSignatures[destination.standardizedFileURL.path] = FileSignature(destination)
        headerProblems[ruleID] = nil
        rules[index].responseHeadersPath = bodies.path(for: destination)
        rules[index].responseHeaders = headers
    }

    /// Writes the headers of a rule to its file, that was not there or could not be read.
    func createHeadersFile(for ruleID: MockRule.ID) throws {
        guard let rule = rules.first(where: { $0.id == ruleID }), let url = bodies.url(for: rule.responseHeadersPath) else { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(MockConfigFile.headersFileContent(rule.responseHeaders).utf8).write(to: url, options: .atomic)
        headerSignatures[url.standardizedFileURL.path] = FileSignature(url)
        headerProblems[ruleID] = nil
    }

    // MARK: Configuration file

    /// Works on another configuration file from now on: its rules replace the ones displayed, and the
    /// changes made here are saved to it.
    func open(_ url: URL) {
        configURL = url
        if !isIsolated {
            defaults.set(usesDefaultConfig ? nil : url.path, forKey: Key.configPath)
        }
        selectedRuleID = nil
        configError = nil
        load()
        selectedRuleID = rules.first?.id
    }

    /// Goes back to the default configuration file, `~/.rcproxydesktop/mocks.json`.
    func openDefaultConfig() {
        open(defaultConfigURL)
    }

    /// Starts a new, empty configuration file, and works on it from now on.
    func createConfiguration(at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(MockConfigFile.encode([]).utf8).write(to: url, options: .atomic)
        open(url)
    }

    /// Adds the rules of another configuration file to the current ones, and copies their bodies to
    /// the folders of their URLs. Returns the number of rules added.
    @discardableResult
    func importRules(from url: URL) throws -> Int {
        var imported = try MockConfigFile.decode(try Data(contentsOf: url))
        let source = MockBodyResolver(baseDirectory: url.deletingLastPathComponent())
        let target = bodies

        /// A body that cannot be copied (missing file) keeps pointing at where it should be.
        func importedBody(of rule: MockRule, kind: BodyKind) -> String {
            let path = rule.filePath(kind)
            guard let body = source.url(for: path) else { return path }
            guard source.fileExists(at: path), let data = try? Data(contentsOf: body) else { return target.path(for: body) }
            let destination = freeBodyURL(for: rule, kind: kind)
            do {
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: destination, options: .atomic)
                return target.path(for: destination)
            } catch {
                return target.path(for: body)
            }
        }

        for index in imported.indices {
            if rules.contains(where: { $0.id == imported[index].id }) {
                imported[index].id = UUID()
            }
            imported[index].responseBodyPath = importedBody(of: imported[index], kind: .response)
            imported[index].requestBodyPath = importedBody(of: imported[index], kind: .request)
            imported[index].responseHeadersPath = importedBody(of: imported[index], kind: .responseHeaders)
        }
        guard !imported.isEmpty else { return 0 }
        rules.append(contentsOf: imported)
        selectedRuleID = imported.first?.id
        return imported.count
    }

    /// Writes a copy of the rules meant to be shared: the configuration file, and every body copied to
    /// a `mocks` folder next to it, in the folders of the URLs, so that the whole folder can be sent
    /// or committed as it is.
    func export(to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        let exportedMocks = directory.appendingPathComponent("mocks", isDirectory: true)
        let resolver = bodies
        var copies: [URL: String] = [:]
        var used = Set<String>()

        func exportedPath(of rule: MockRule, kind: BodyKind) throws -> String {
            let path = rule.filePath(kind)
            guard let source = resolver.url(for: path), resolver.fileExists(at: path) else { return path }
            if let copy = copies[source] { return copy }
            let destination = Self.freeURL(after: Self.conventionalURL(for: rule, kind: kind, in: exportedMocks)) {
                used.contains($0.standardizedFileURL.path)
            }
            used.insert(destination.standardizedFileURL.path)
            if destination.standardizedFileURL != source {
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(contentsOf: source).write(to: destination, options: .atomic)
            }
            let relative = MockBodyResolver(baseDirectory: directory).path(for: destination)
            copies[source] = relative
            return relative
        }

        var exported = rules
        for index in exported.indices {
            exported[index].responseBodyPath = try exportedPath(of: exported[index], kind: .response)
            exported[index].requestBodyPath = try exportedPath(of: exported[index], kind: .request)
            exported[index].responseHeadersPath = try exportedPath(of: exported[index], kind: .responseHeaders)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(MockConfigFile.encode(exported).utf8).write(to: url, options: .atomic)
    }

    /// Reads the configuration file again when it was changed outside of the app.
    func reloadIfChanged() {
        if FileSignature(configURL) != lastSignature {
            load()
        } else {
            readHeaderFiles(changedOnly: true)
        }
    }

    /// Reads the configuration file, whatever its date.
    func reload() {
        load()
    }

    /// Reads the configuration file, then moves the bodies that are not where their URL says
    /// (rules written by hand, or before the bodies followed the URLs).
    private func load() {
        loadFile()
        relocateAllBodies()
        // Headers written in the configuration file (by hand, or before they had files): they get theirs.
        if rules.contains(where: { $0.mocksResponse && $0.responseHeadersPath.isEmpty && !$0.urlPattern.isEmpty }) {
            writeHeaderFiles()
            save()
        }
    }

    private func loadFile() {
        isLoading = true
        defer { isLoading = false }
        lastSignature = FileSignature(configURL)

        guard FileManager.default.fileExists(atPath: configURL.path) else {
            // No file yet: it is created with the first rule.
            rules = []
            configError = nil
            return
        }
        do {
            rules = try MockConfigFile.decode(try Data(contentsOf: configURL))
            configError = nil
            readHeaderFiles(changedOnly: false)
        } catch {
            // Keep the rules loaded before: a typo made in an editor must not empty the window.
            configError = error.localizedDescription
        }
        if let selectedRuleID, !rules.contains(where: { $0.id == selectedRuleID }) {
            self.selectedRuleID = nil
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(MockConfigFile.encode(rules).utf8).write(to: configURL, options: .atomic)
            configError = nil
        } catch {
            configError = "Could not save: \(error.localizedDescription)"
        }
        lastSignature = FileSignature(configURL)
    }

    // MARK: Rules of the previous version

    /// Before the configuration file, rules were kept in the preferences, bodies included.
    private struct LegacyRule: Decodable {
        struct Header: Decodable {
            var name: String?
            var value: String?
        }
        var id: UUID?
        var name: String?
        var isEnabled: Bool?
        var matchKind: String?
        var pattern: String?
        var method: String?
        var modifiesRequest: Bool?
        var requestURL: String?
        var requestHost: String?
        var requestHeaders: [Header]?
        var replacesRequestBody: Bool?
        var requestBody: String?
        var mocksResponse: Bool?
        var statusCode: Int?
        var responseHeaders: [Header]?
        var responseBody: String?
        var delayMilliseconds: Int?
    }

    private func migrateLegacyRules() {
        guard usesDefaultConfig, !FileManager.default.fileExists(atPath: configURL.path),
              let json = defaults.string(forKey: Key.legacyRules),
              let legacy = try? JSONDecoder().decode([LegacyRule].self, from: Data(json.utf8)), !legacy.isEmpty else { return }

        for old in legacy {
            var rule = MockRule()
            rule.id = old.id ?? UUID()
            rule.name = old.name ?? ""
            rule.isEnabled = old.isEnabled ?? true
            let target = MockRule.legacyTarget(match: old.matchKind, pattern: old.pattern ?? "")
            rule.baseURL = target.baseURL
            rule.path = target.path
            rule.method = old.method ?? ""
            rule.modifiesRequest = old.modifiesRequest ?? false
            rule.requestURL = old.requestURL ?? ""
            rule.requestHost = old.requestHost ?? ""
            rule.requestHeaders = (old.requestHeaders ?? []).map { HeaderField(name: $0.name ?? "", value: $0.value ?? "") }
            rule.replacesRequestBody = old.replacesRequestBody ?? false
            rule.mocksResponse = old.mocksResponse ?? false
            rule.statusCode = old.statusCode ?? 200
            if let headers = old.responseHeaders {
                rule.responseHeaders = headers.map { HeaderField(name: $0.name ?? "", value: $0.value ?? "") }
            }
            rule.delayMilliseconds = old.delayMilliseconds ?? 0
            rules.append(rule)
            if let body = old.responseBody, !body.isEmpty {
                _ = try? createBodyFile(for: rule.id, kind: .response, text: body)
            }
            if let body = old.requestBody, !body.isEmpty {
                _ = try? createBodyFile(for: rule.id, kind: .request, text: body)
            }
        }
        if FileManager.default.fileExists(atPath: configURL.path) {
            defaults.removeObject(forKey: Key.legacyRules)
        }
    }
}

/// Enough of a file to notice that it changed.
struct FileSignature: Equatable {
    let modificationDate: Date
    let size: Int

    /// `nil` when there is no file.
    init?(_ url: URL) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let date = attributes[.modificationDate] as? Date else { return nil }
        modificationDate = date
        size = (attributes[.size] as? NSNumber)?.intValue ?? 0
    }
}
