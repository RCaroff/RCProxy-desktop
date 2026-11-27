//
//  MockBodyDocument.swift
//  RCProxy Desktop
//

import AppKit
import Foundation
import Observation

/// The body of a rule while it is displayed: the text of its JSON file, saved as it is typed.
///
/// A rule without file gets one, next to the configuration file, with the first characters typed.
/// Changes made to the file in another app show up here.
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
            guard text != oldValue, !isLoading else { return }
            isDirty = true
            scheduleSave()
        }
    }
    private(set) var state: State = .noFile
    private(set) var saveError: String?

    @ObservationIgnored private weak var store: MockStore?
    @ObservationIgnored private var ruleID = UUID()
    @ObservationIgnored private var kind = MockStore.BodyKind.response
    /// The file the text was read from, or last written to.
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var signature: FileSignature?
    @ObservationIgnored private var isLoading = false
    @ObservationIgnored private var isDirty = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var terminationObserver: (any NSObjectProtocol)?

    /// How long after the last keystroke the file is written.
    static let saveDelay: Duration = .milliseconds(400)

    func attach(to store: MockStore, ruleID: MockRule.ID, kind: MockStore.BodyKind) {
        self.store = store
        self.ruleID = ruleID
        self.kind = kind
        if terminationObserver == nil {
            // Nothing typed is lost when the app quits within the save delay.
            terminationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.flush() }
            }
        }
    }

    /// Shows the file a path of the configuration points at. Called whenever the path of the rule changes,
    /// including right after this document created the file itself.
    func load(_ path: String) {
        guard let store else { return }
        let url = store.bodies.url(for: path)
        if url == fileURL, state == .loaded || (url == nil && state == .noFile) { return }

        // Text typed for the previous file goes to that file.
        flush()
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
        isDirty = false
    }

    /// Reads the file again when it was changed, created or deleted outside of the app.
    func reloadIfChanged() {
        guard !isDirty, let fileURL else { return }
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

    /// Creates the file the rule points at, empty. Falls back to a new file next to the configuration.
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

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: Self.saveDelay)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Writes what was typed, now.
    func flush() {
        saveTask?.cancel()
        saveTask = nil
        guard isDirty, let store else { return }
        isDirty = false
        do {
            if let fileURL {
                guard state == .loaded else { return }
                try Data(text.utf8).write(to: fileURL, options: .atomic)
                signature = FileSignature(fileURL)
            } else {
                // No file yet: nothing to create for an empty body.
                guard !text.isEmpty else { return }
                let path = try store.createBodyFile(for: ruleID, kind: kind, text: text)
                fileURL = store.bodies.url(for: path)
                signature = fileURL.flatMap(FileSignature.init)
                state = .loaded
            }
            saveError = nil
        } catch {
            saveError = "Could not save the file: \(error.localizedDescription)"
        }
    }
}
