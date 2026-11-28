//
//  UnsavedChanges.swift
//  RCProxy Desktop
//
//  Bodies of mocks are saved on demand: closing a window, or quitting, asks what to do with the changes.
//

import AppKit
import SwiftUI

enum UnsavedChangesAlert {
    enum Choice {
        case save, discard, backToEdit
    }

    @MainActor
    static func ask(_ message: String) -> Choice {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = "Your changes are lost if you don’t save them."
        alert.addButton(withTitle: "Save changes")
        alert.addButton(withTitle: "Discard changes")
        let back = alert.addButton(withTitle: "Back to edit")
        back.keyEquivalent = "\u{1b}"
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .save
        case .alertSecondButtonReturn: return .discard
        default: return .backToEdit
        }
    }
}

/// What Save (⌘S) saves in the key window.
struct MockDocumentsKey: FocusedValueKey {
    typealias Value = MockDocumentGroup
}

extension FocusedValues {
    var mockDocuments: MockDocumentGroup? {
        get { self[MockDocumentsKey.self] }
        set { self[MockDocumentsKey.self] = newValue }
    }
}

/// Asks before the window closes while bodies of `group` have unsaved changes, and shows the edited dot
/// of the close button meanwhile.
struct UnsavedChangesGuard: NSViewRepresentable {
    let group: MockDocumentGroup
    let message: String

    func makeCoordinator() -> CloseInterceptor {
        CloseInterceptor()
    }

    func makeNSView(context: Context) -> WindowWatcherView {
        let view = WindowWatcherView()
        let coordinator = context.coordinator
        view.windowDidChange = { [weak coordinator] window in coordinator?.install(on: window) }
        return view
    }

    func updateNSView(_ view: WindowWatcherView, context: Context) {
        let coordinator = context.coordinator
        coordinator.group = group
        coordinator.message = message
        coordinator.install(on: view.window)
        view.window?.isDocumentEdited = group.hasChanges
    }

    static func dismantleNSView(_ view: WindowWatcherView, coordinator: CloseInterceptor) {
        coordinator.uninstall()
    }

    final class WindowWatcherView: NSView {
        var windowDidChange: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            windowDidChange?(window)
        }
    }

    /// Stands in front of the delegate SwiftUI gave the window: answers whether the window may close,
    /// and passes everything else on.
    @MainActor
    final class CloseInterceptor: NSObject, NSWindowDelegate {
        weak var group: MockDocumentGroup?
        var message = ""
        private weak var window: NSWindow?
        private weak var original: NSWindowDelegate?

        func install(on window: NSWindow?) {
            guard let window else { return }
            if self.window !== window {
                uninstall()
                self.window = window
            }
            if window.delegate !== self {
                original = window.delegate
                window.delegate = self
            }
        }

        func uninstall() {
            if let window, window.delegate === self {
                window.delegate = original
            }
            window = nil
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            if let group, group.hasChanges {
                switch UnsavedChangesAlert.ask(message) {
                case .save:
                    group.saveAll()
                    // Could not be saved: the error shows in the window, which stays open.
                    if group.hasChanges { return false }
                case .discard:
                    group.discardAll()
                case .backToEdit:
                    return false
                }
            }
            return original?.windowShouldClose?(sender) ?? true
        }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || (original?.responds(to: selector) ?? false)
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            if original?.responds(to: selector) == true { return original }
            return super.forwardingTarget(for: selector)
        }
    }
}

/// Quitting with unsaved bodies asks first, like closing their window.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let unsaved = MockBodyDocument.unsaved
        guard !unsaved.isEmpty else { return .terminateNow }
        let message = unsaved.count == 1
            ? "Do you want to save the changes made to the body of a mock?"
            : "Do you want to save the changes made to \(unsaved.count) bodies of mocks?"
        switch UnsavedChangesAlert.ask(message) {
        case .save:
            unsaved.forEach { $0.save() }
            return unsaved.contains(where: \.hasChanges) ? .terminateCancel : .terminateNow
        case .discard:
            return .terminateNow
        case .backToEdit:
            return .terminateCancel
        }
    }
}
