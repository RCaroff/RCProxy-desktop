//
//  SidebarView.swift
//  RCProxy Desktop
//

import SwiftUI

/// The apps found on the local network.
struct SidebarView: View {

    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        List(selection: $model.selectedDeviceID) {
            if !model.devices.isEmpty {
                Section("Devices") {
                    ForEach(model.devices) { device in
                        DeviceRow(device: device)
                            .tag(device.id)
                            .contextMenu { DeviceMenu(device: device) }
                    }
                }
            }
        }
        .overlay {
            if model.devices.isEmpty {
                ContentUnavailableView {
                    Label("No Device", systemImage: "antenna.radiowaves.left.and.right")
                } description: {
                    Text("Open RCProxy in your app and turn on the “RCProxy Desktop” toggle: the app shows up here.")
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footer
        }
    }

    @ViewBuilder
    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            Group {
                if let error = model.browsingError {
                    Label("Cannot search the local network: \(error)", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                } else {
                    Label("Searching the local network", systemImage: "dot.radiowaves.left.and.right")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(.bar)
    }
}

private struct DeviceRow: View {

    @Environment(AppModel.self) private var model
    let device: DeviceSession

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: device.symbolName)
                .font(.title3)
                .frame(width: 26)
                .foregroundStyle(device.isAvailable ? .primary : .tertiary)

            VStack(alignment: .leading, spacing: 2) {
                Text(device.title)
                    .lineLimit(1)
                if !device.subtitle.isEmpty {
                    Text(device.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            status
        }
        .padding(.vertical, 3)
        .opacity(device.isAvailable ? 1 : 0.7)
    }

    @ViewBuilder
    private var status: some View {
        switch device.connection {
        case .connected:
            Circle()
                .fill(.green)
                .frame(width: 8, height: 8)
                .help("Connected")
        case .connecting:
            ProgressView()
                .controlSize(.small)
                .help("Waiting for the device to accept")
        case .disconnected:
            if device.isAvailable {
                Button("Connect") {
                    model.connect(device)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Text("Offline")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

/// Actions on a device, shared by the sidebar and the menu bar.
struct DeviceMenu: View {

    @Environment(AppModel.self) private var model
    let device: DeviceSession

    var body: some View {
        if device.connection == .disconnected {
            Button("Connect") { model.connect(device) }
                .disabled(!device.isAvailable)
        } else {
            Button("Disconnect") { model.disconnect(device) }
        }

        Toggle("Connect Automatically", isOn: Binding(
            get: { model.connectsAutomatically(device) },
            set: { model.setAutoConnect($0, for: device) }
        ))

        Divider()

        Button("Clear Requests") { model.clear(device) }
            .disabled(device.requests.isEmpty)

        if !device.isAvailable {
            Button("Remove", role: .destructive) { model.remove(device) }
        }
    }
}
