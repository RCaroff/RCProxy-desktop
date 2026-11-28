//
//  RCProxyDesktopApp.swift
//  RCProxy Desktop
//
//  The desktop client of RCProxy: shows, in real time, the network requests of the apps
//  whose "RCProxy Desktop" switch is on.
//

import SwiftUI

@main
struct RCProxyDesktopApp: App {

    @State private var model = AppModel()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("RCProxy Desktop", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 940, minHeight: 520)
                .task { model.start() }
        }
        .defaultSize(width: 1440, height: 820)
        .commands {
            AppCommands(model: model)
        }

        Window("Mocks", id: "mocks") {
            MocksView()
                .environment(model)
        }
        .defaultSize(width: 980, height: 680)

        // A body of a mock, in a window of its own.
        WindowGroup("Mock Body", id: "mock-body", for: MockBodyTarget.self) { $target in
            if let target {
                MockBodyWindow(target: target)
                    .environment(model)
            }
        }
        .defaultSize(width: 1000, height: 800)

        Settings {
            SettingsView()
        }
    }
}
