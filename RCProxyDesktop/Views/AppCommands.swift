//
//  AppCommands.swift
//  RCProxy Desktop
//

import AppKit
import SwiftUI

/// The menu bar.
struct AppCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow
    @AppStorage(RequestsLayout.storageKey) private var layout: RequestsLayout = .sideBySide
    /// The bodies of mocks shown in the key window, if any: ⌘S saves them there.
    @FocusedValue(\.mockDocuments) private var mockDocuments

    var body: some Commands {
        // A single window: nothing to create.
        CommandGroup(replacing: .newItem) {}

        CommandGroup(before: .toolbar) {
            Button(layout.toggled.title) { layout = layout.toggled }
                .keyboardShortcut("l", modifiers: [.command, .option])
            Divider()
        }

        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Copy URL") {
                withSelectedRecord { Pasteboard.copy($0.item.fullURL) }
            }
            .keyboardShortcut("u", modifiers: [.command, .shift])

            Button("Copy as cURL") {
                withSelectedRecord { Pasteboard.copy($0.item.cURL) }
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
        }

        // The app has no File menu: saving lives here. In a window showing bodies of mocks, ⌘S saves them
        // (the window also handles it by itself); elsewhere, it saves the response body of the selected request.
        CommandMenu("Requests") {
            if let mockDocuments {
                Button("Save Body") { mockDocuments.saveAll() }
                    .keyboardShortcut("s")
            } else {
                Button("Save Response Body…") {
                    withSelectedRecord { BodyText.save($0.item.responseBodyData, name: "\($0.exportName)_response-body") }
                }
                .keyboardShortcut("s")
            }

            Divider()

            Button("Clear") {
                model.clearSelectedDevice()
            }
            .keyboardShortcut("k")

            Divider()

            Button("Edit and Resend…") {
                withSelectedRecord { model.editAndResend($0) }
            }
            .keyboardShortcut("r")

            Button("Create Mock…") {
                withSelectedRecord {
                    model.createMock(from: $0)
                    openWindow(id: "mocks")
                }
            }
            .keyboardShortcut("m", modifiers: [.command, .option])

            Button("Mocks") { openWindow(id: "mocks") }
                .keyboardShortcut("m", modifiers: [.command, .shift])

            Divider()

            Button("Show All") { model.statusFilter = .all }
                .keyboardShortcut("1")
            Button("Show Success Only") { model.statusFilter = .success }
                .keyboardShortcut("2")
            Button("Show Errors Only") { model.statusFilter = .errors }
                .keyboardShortcut("3")

            Divider()

            Button("Connect or Disconnect Device") {
                if let device = model.selectedDevice {
                    model.toggleConnection(device)
                } else {
                    NSSound.beep()
                }
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])
        }
    }

    private func withSelectedRecord(_ action: (RequestRecord) -> Void) {
        if let record = model.selectedRecord {
            action(record)
        } else {
            NSSound.beep()
        }
    }
}
