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

        Settings {
            SettingsView()
        }
    }
}
