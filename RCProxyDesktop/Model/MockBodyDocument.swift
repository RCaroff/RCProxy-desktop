//
//  MockBodyDocument.swift
//  RCProxy Desktop
//

import AppKit
import Foundation
import Observation

/// The body of a rule while it is displayed: the text of its JSON file, saved on demand (Save, ⌘S).
///
/// A rule without file gets one, in the folder of its URL, at the first save. Changes made to the file in
/// another app show up here, as long as nothing typed here is waiting to be saved.
@MainActor
@Observable
final class MockBodyDocument {

    enum State: Equatable {
        /// The rule has no body file yet.
        case noFile
        case loaded
        /// The rule points at a file that is not there.
        case missing
        case failed(String)
    }

    var text = "" {
        didSet {
            guard !isLoading, text != oldValue else { return }
            hasChanges = true
        }
    }
    private(set) var state: State = .noFile
    private(set) var saveError: String?
    /// Something was typed since the file was read or saved.
    private(set) var hasChanges = false

    @ObservationIgnored private weak var store: MockStore?
    @ObservationIgnored private var ruleID = UUID()
    @ObservationIgnored private var kind = MockStore.BodyKind.response
    /// The file the text was read from, or last written to.
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var signature: FileSignature?
    @ObservationIgnored private var isLoading = false
    @ObservationIgnored private var moveObserver: (any NSObjectProtocol)?

    /// Every document alive, to find the unsaved ones when the app quits.
    @ObservationIgnored static let live = NSHashTable<MockBodyDocument>.weakObjects()

    init() {
        Self.live.add(self)
    }

    static var unsaved: [MockBodyDocument] {
        live.allObjects.filter(\.hasChanges)
    }

    func attach(to store: MockStore, ruleID: MockRule.ID, kind: MockStore.BodyKind) {
        self.store = store
        self.ruleID = ruleID
        self.kind = kind
        if moveObserver == nil {
            // The file is about to follow a new URL: what was typed goes into it before it moves.
            moveObserver = NotificationCenter.default.addObserver(
                forName: MockStore.bodiesWillMove, object: store, queue: nil
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.save() }
            }
        }
    }

    /// Shows the file a path of the configuration points at. Called whenever the path of the rule changes,
    /// including right after this document created the file itself.
    func load(_ path: String) {
        guard let store else { return }
        let url = store.bodies.url(for: path)
        if url == fileURL, state == .loaded || (url == nil && state == .noFile) { return }

        fileURL = url
        signature = nil
        saveError = nil
        guard let url else {
            setText("")
            state = .noFile
            return
        }
        read(url)
    }

    private func read(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            setText("")
            state = .missing
            return
        }
        do {
            let data = try Data(contentsOf: url)
            guard let string = String(data: data, encoding: .utf8) else {
                setText("")
                state = .failed("This file is not text.")
                return
            }
            setText(string)
            signature = FileSignature(url)
            state = .loaded
        } catch {
            setText("")
            state = .failed(error.localizedDescription)
        }
    }

    private func setText(_ newText: String) {
        isLoading = true
        text = newText
        isLoading = false
        hasChanges = false
    }

    /// Reads the file again when it was changed, created or deleted outside of the app.
    func reloadIfChanged() {
        guard !hasChanges, let fileURL else { return }
        let current = FileSignature(fileURL)
        switch state {
        case .missing, .failed:
            if current != nil { read(fileURL) }
        case .loaded:
            if current == nil {
                setText("")
                state = .missing
            } else if current != signature {
                read(fileURL)
            }
        case .noFile:
            break
        }
    }

    /// Creates the file the rule points at, empty. Falls back to a new file in the folder of the URL.
    func createMissingFile() {
        guard let store else { return }
        do {
            if let fileURL {
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data().write(to: fileURL, options: .atomic)
                read(fileURL)
            } else {
                try store.createBodyFile(for: ruleID, kind: kind, text: "")
            }
        } catch {
            fileURL = nil
            state = .noFile
            if (try? store.createBodyFile(for: ruleID, kind: kind, text: "")) == nil {
                saveError = "Could not create the file: \(error.localizedDescription)"
            }
        }
    }

    /// Writes what was typed. Does nothing when nothing changed.
    func save() {
        // The editors hand large texts over after a pause in the typing: get the latest one.
        NotificationCenter.default.post(name: CodeTextView.commitPendingTextNotification, object: nil)
        guard hasChanges, let store else { return }
        do {
            if let fileURL {
                guard state == .loaded else { return }
                try Data(text.utf8).write(to: fileURL, options: .atomic)
                signature = FileSignature(fileURL)
            } else {
                // No file yet: nothing to create for an empty body.
                guard !text.isEmpty else {
                    hasChanges = false
                    return
                }
                let path = try store.createBodyFile(for: ruleID, kind: kind, text: text)
                fileURL = store.bodies.url(for: path)
                signature = fileURL.flatMap(FileSignature.init)
                state = .loaded
            }
            hasChanges = false
            saveError = nil
        } catch {
            saveError = "Could not save the file: \(error.localizedDescription)"
        }
    }

    /// Forgets what was typed: back to the content of the file.
    func discard() {
        NotificationCenter.default.post(name: CodeTextView.commitPendingTextNotification, object: nil)
        guard hasChanges else { return }
        if let fileURL {
            read(fileURL)
        } else {
            setText("")
        }
        saveError = nil
    }

    /// Kept for the callers that only need what was typed to be on disk.
    func flush() {
        save()
    }
}

/// The body documents shown in a window: what Save (⌘S) saves, and what closing the window asks about.
@MainActor
@Observable
final class MockDocumentGroup {
    @ObservationIgnored private let documents = NSHashTable<MockBodyDocument>.weakObjects()
    /// Bumped when documents come and go, so that `hasChanges` is observed again.
    private var revision = 0

    func add(_ document: MockBodyDocument) {
        documents.add(document)
        revision += 1
    }

    func remove(_ document: MockBodyDocument) {
        documents.remove(document)
        revision += 1
    }

    var hasChanges: Bool {
        _ = revision
        return documents.allObjects.contains(where: \.hasChanges)
    }

    func saveAll() {
        documents.allObjects.forEach { $0.save() }
    }

    func discardAll() {
        documents.allObjects.forEach { $0.discard() }
    }
}
