//
//  MockStore.swift
//  RCProxy Desktop
//

import AppKit
import Foundation
import Observation
import RCProxyCore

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
/// it is edited outside of the app; their bodies live in JSON files, in a `bodies` folder next to it.
///
/// By default everything is in `~/.rcproxydesktop`: the configuration files, the bodies created by the
/// app, and the copies of the bodies that were imported.
@MainActor
@Observable
final class MockStore {

    enum BodyKind: Sendable {
        case response, request
    }

    var rules: [MockRule] = [] {
        didSet { if rules != oldValue, !isLoading { save() } }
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
              !files.fileExists(atPath: folder.appendingPathComponent("bodies").path) else { return }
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

    /// Where the body files created or imported by the app go: next to the configuration file.
    var bodiesDirectory: URL {
        configURL.deletingLastPathComponent().appendingPathComponent("bodies", isDirectory: true)
    }

    var usesDefaultConfig: Bool {
        configURL.standardizedFileURL == defaultConfigURL.standardizedFileURL
    }

    /// `true` when a rule points at a body file that is not there.
    func hasMissingBody(_ rule: MockRule) -> Bool {
        let resolver = bodies
        if rule.mocksResponse, !rule.responseBodyPath.isEmpty, !resolver.fileExists(at: rule.responseBodyPath) { return true }
        if rule.modifiesRequest, rule.replacesRequestBody, !rule.requestBodyPath.isEmpty, !resolver.fileExists(at: rule.requestBodyPath) { return true }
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
        // The files of the bodies folder used by this rule go with it, unless another rule uses them.
        for path in [removed.responseBodyPath, removed.requestBodyPath] where !path.isEmpty {
            guard let url = bodies.url(for: path), isManaged(url), !isReferenced(path),
                  !isUsedByAnotherConfiguration(url) else { continue }
            if isIsolated {
                try? FileManager.default.removeItem(at: url)
            } else {
                try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
            }
        }
    }

    func duplicate(_ id: MockRule.ID) {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
        var copy = rules[index]
        copy.id = UUID()
        copy.name = copy.displayName + " copy"
        // Bodies created by the app are duplicated too: editing the copy must not change the original.
        copy.responseBodyPath = duplicatedBody(at: copy.responseBodyPath, name: copy.displayName, kind: .response)
        copy.requestBodyPath = duplicatedBody(at: copy.requestBodyPath, name: copy.displayName, kind: .request)
        rules.insert(copy, at: index + 1)
        selectedRuleID = copy.id
    }

    private func duplicatedBody(at path: String, name: String, kind: BodyKind) -> String {
        guard let source = bodies.url(for: path), isManaged(source), let data = try? Data(contentsOf: source) else { return path }
        let destination = newBodyURL(named: name, kind: kind)
        do {
            try FileManager.default.createDirectory(at: bodiesDirectory, withIntermediateDirectories: true)
            try data.write(to: destination, options: .atomic)
            return bodies.path(for: destination)
        } catch {
            return path
        }
    }

    // MARK: Bodies

    func bodyPath(of ruleID: MockRule.ID, kind: BodyKind) -> String {
        guard let rule = rules.first(where: { $0.id == ruleID }) else { return "" }
        return kind == .response ? rule.responseBodyPath : rule.requestBodyPath
    }

    func setBodyPath(_ path: String, for ruleID: MockRule.ID, kind: BodyKind) {
        guard let index = rules.firstIndex(where: { $0.id == ruleID }) else { return }
        switch kind {
        case .response: rules[index].responseBodyPath = path
        case .request: rules[index].requestBodyPath = path
        }
    }

    /// Uses an existing file as the body of a rule. The file is copied to the bodies folder, so that
    /// everything the rules need stays together; the original is left untouched.
    func importBodyFile(_ url: URL, for ruleID: MockRule.ID, kind: BodyKind) throws {
        setBodyPath(try importedPath(for: url), for: ruleID, kind: kind)
    }

    /// The path, as written in the configuration, of a file brought into the bodies folder.
    /// A file that already lives next to the configuration is used where it is.
    private func importedPath(for source: URL) throws -> String {
        let source = source.standardizedFileURL
        let configDirectory = configURL.deletingLastPathComponent().standardizedFileURL.path
        if source.path.hasPrefix(configDirectory + "/") {
            return bodies.path(for: source)
        }
        let data = try Data(contentsOf: source)
        try FileManager.default.createDirectory(at: bodiesDirectory, withIntermediateDirectories: true)

        let name = source.deletingPathExtension().lastPathComponent
        let suffix = source.pathExtension.isEmpty ? "" : ".\(source.pathExtension)"
        var candidate = bodiesDirectory.appendingPathComponent(name + suffix)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            // Same name, same content: this file was already imported.
            if (try? Data(contentsOf: candidate)) == data {
                return bodies.path(for: candidate)
            }
            candidate = bodiesDirectory.appendingPathComponent("\(name)-\(number)\(suffix)")
            number += 1
        }
        try data.write(to: candidate, options: .atomic)
        return bodies.path(for: candidate)
    }

    /// Creates a body file next to the configuration, and points the rule at it. Returns its path.
    @discardableResult
    func createBodyFile(for ruleID: MockRule.ID, kind: BodyKind, text: String) throws -> String {
        guard let rule = rules.first(where: { $0.id == ruleID }) else { throw CocoaError(.fileNoSuchFile) }
        let url = newBodyURL(named: rule.displayName, kind: kind)
        try FileManager.default.createDirectory(at: bodiesDirectory, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
        let path = bodies.path(for: url)
        setBodyPath(path, for: ruleID, kind: kind)
        return path
    }

    /// A free file name in the bodies folder, after the name of the rule: `home-empty.json`.
    private func newBodyURL(named name: String, kind: BodyKind) -> URL {
        let base = Self.slug(name) + (kind == .request ? "-request" : "")
        var candidate = bodiesDirectory.appendingPathComponent("\(base).json")
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = bodiesDirectory.appendingPathComponent("\(base)-\(suffix).json")
            suffix += 1
        }
        return candidate
    }

    /// `GET /v3/home (empty)` → `get-v3-home-empty`
    static func slug(_ name: String) -> String {
        var slug = ""
        for scalar in name.lowercased().unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar), scalar.isASCII {
                slug.unicodeScalars.append(scalar)
            } else if !slug.isEmpty, !slug.hasSuffix("-") {
                slug.append("-")
            }
        }
        while slug.hasSuffix("-") { slug.removeLast() }
        return slug.isEmpty ? "body" : String(slug.prefix(48))
    }

    /// Created or imported by the app: in the bodies folder of the configuration.
    private func isManaged(_ url: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(bodiesDirectory.standardizedFileURL.path + "/")
    }

    private func isReferenced(_ path: String) -> Bool {
        guard let url = bodies.url(for: path) else { return false }
        return rules.contains { rule in
            [rule.responseBodyPath, rule.requestBodyPath].contains { bodies.url(for: $0) == url }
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
                [rule.responseBodyPath, rule.requestBodyPath].contains { resolver.url(for: $0) == url }
            }
            if isUsed { return true }
        }
        return false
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
    /// the bodies folder. Returns the number of rules added.
    @discardableResult
    func importRules(from url: URL) throws -> Int {
        var imported = try MockConfigFile.decode(try Data(contentsOf: url))
        let source = MockBodyResolver(baseDirectory: url.deletingLastPathComponent())
        let target = bodies

        /// A body that cannot be copied (missing file) keeps pointing at where it should be.
        func importedBody(_ path: String) -> String {
            guard let body = source.url(for: path) else { return path }
            if source.fileExists(at: path), let copied = try? importedPath(for: body) { return copied }
            return target.path(for: body)
        }

        for index in imported.indices {
            if rules.contains(where: { $0.id == imported[index].id }) {
                imported[index].id = UUID()
            }
            imported[index].responseBodyPath = importedBody(imported[index].responseBodyPath)
            imported[index].requestBodyPath = importedBody(imported[index].requestBodyPath)
        }
        guard !imported.isEmpty else { return 0 }
        rules.append(contentsOf: imported)
        selectedRuleID = imported.first?.id
        return imported.count
    }

    /// Writes a copy of the rules meant to be shared: the configuration file, and every body copied to
    /// a `bodies` folder next to it, so that the whole folder can be sent or committed as it is.
    func export(to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        let exportedBodies = directory.appendingPathComponent("bodies", isDirectory: true)
        let resolver = bodies
        var names: [URL: String] = [:]
        var usedNames = Set<String>()

        func exportedPath(_ path: String) throws -> String {
            guard let source = resolver.url(for: path), resolver.fileExists(at: path) else { return path }
            if let name = names[source] { return "bodies/\(name)" }
            var name = source.lastPathComponent
            var suffix = 2
            while usedNames.contains(name) {
                name = "\(source.deletingPathExtension().lastPathComponent)-\(suffix).\(source.pathExtension)"
                suffix += 1
            }
            usedNames.insert(name)
            names[source] = name
            let destination = exportedBodies.appendingPathComponent(name)
            if destination.standardizedFileURL != source {
                try FileManager.default.createDirectory(at: exportedBodies, withIntermediateDirectories: true)
                try Data(contentsOf: source).write(to: destination, options: .atomic)
            }
            return "bodies/\(name)"
        }

        var exported = rules
        for index in exported.indices {
            exported[index].responseBodyPath = try exportedPath(exported[index].responseBodyPath)
            exported[index].requestBodyPath = try exportedPath(exported[index].requestBodyPath)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(MockConfigFile.encode(exported).utf8).write(to: url, options: .atomic)
    }

    /// Reads the configuration file again when it was changed outside of the app.
    func reloadIfChanged() {
        if FileSignature(configURL) != lastSignature {
            load()
        }
    }

    /// Reads the configuration file, whatever its date.
    func reload() {
        load()
    }

    private func load() {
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
            rule.matchKind = old.matchKind.flatMap(MockRule.MatchKind.init(rawValue:)) ?? .domain
            rule.pattern = old.pattern ?? ""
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
