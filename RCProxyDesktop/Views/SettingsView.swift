//
//  SettingsView.swift
//  RCProxy Desktop
//

import SwiftUI

struct SettingsView: View {

    @AppStorage("maxRequestsPerDevice") private var maxRequests = AppModel.defaultMaxRequests
    @AppStorage("autoConnectNewDevices") private var autoConnectNewDevices = false

    var body: some View {
        Form {
            Toggle("Connect to new devices automatically", isOn: $autoConnectNewDevices)
            Text("Devices still ask their user before sending anything. Devices you already connected to reconnect on their own.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Stepper(value: $maxRequests, in: 100...20_000, step: 100) {
                LabeledContent("Requests kept per device") {
                    Text("\(maxRequests)")
                        .monospacedDigit()
                }
            }
            Text("When a device sends more requests, the oldest ones are forgotten.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}
