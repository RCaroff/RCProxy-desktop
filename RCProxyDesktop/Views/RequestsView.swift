//
//  RequestsView.swift
//  RCProxy Desktop
//

import SwiftUI

/// The requests of the selected device, as they happen.
struct RequestsView: View {

    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model

        Group {
            if let device = model.selectedDevice {
                let records = model.visibleRecords
                VStack(spacing: 0) {
                    RequestsTable(device: device, records: records)
                    Divider()
                    StatusBar(device: device, visibleCount: records.count)
                }
            } else {
                ContentUnavailableView(
                    "No Device Selected",
                    systemImage: "sidebar.left",
                    description: Text("Select a device to see its requests.")
                )
            }
        }
        .navigationTitle(model.selectedDevice?.title ?? "RCProxy Desktop")
        .navigationSubtitle(model.selectedDevice?.subtitle ?? "")
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Filter requests")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                RequestsLayoutPicker()

                Picker("Status", selection: $model.statusFilter) {
                    ForEach(StatusFilter.allCases) { filter in
                        Text(filter.title).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .help("Show all the requests, the successful ones, or the errors")

                Button {
                    openWindow(id: "mocks")
                } label: {
                    // Orange while mocks apply: the responses the app gets may not come from the server.
                    let isMocking = !model.mocks.activeRules.isEmpty
                    Label {
                        Text("Mocks")
                    } icon: {
                        Image(systemName: isMocking ? "theatermasks.fill" : "theatermasks")
                            .foregroundStyle(isMocking ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.primary))
                    }
                }
                .help(mocksHelp)

                Button {
                    model.clearSelectedDevice()
                } label: {
                    Label("Clear", systemImage: "trash")
                }
                .help("Clear the requests (⌘K)")
                .disabled(model.selectedDevice?.requests.isEmpty ?? true)
            }
        }
    }
}

extension RequestsView {
    fileprivate var mocksHelp: String {
        let count = model.mocks.activeRules.count
        return count == 0 ? "Mocks (⇧⌘M)" : "Mocks: \(count) active rule\(count > 1 ? "s" : "") (⇧⌘M)"
    }
}

private struct RequestsTable: View {

    @Environment(AppModel.self) private var model
    /// Columns can be hidden and reordered from the contextual menu of the table header.
    @AppStorage("requests.columns") private var columnCustomization: TableColumnCustomization<RequestRecord>
    let device: DeviceSession
    let records: [RequestRecord]

    var body: some View {
        @Bindable var model = model

        Table(
            records,
            selection: $model.selectedRequestID,
            sortOrder: $model.sortOrder,
            columnCustomization: $columnCustomization
        ) {
            TableColumn("Status", value: \.statusCode) { record in
                StatusBadge(record: record)
            }
            .width(min: 46, ideal: 52, max: 64)
            .customizationID("status")
            .disabledCustomizationBehavior(.visibility)

            TableColumn("Method", value: \.method) { record in
                Text(record.method)
                    .font(.system(.body, design: .monospaced))
            }
            .width(min: 50, ideal: 60, max: 80)
            .customizationID("method")

            TableColumn("Host", value: \.host) { record in
                Text(record.host)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .width(min: 70, ideal: 150)
            .customizationID("host")

            TableColumn("Path", value: \.pathAndQuery) { record in
                HStack(spacing: 5) {
                    // Resent, modified or mocked by this Mac.
                    if let note = record.note {
                        Image(systemName: note.symbolName)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .help(note.explanation)
                    }
                    (Text(record.path) + Text(record.query.isEmpty ? "" : "?\(record.query)").foregroundStyle(.secondary))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(record.item.fullURL)
                }
            }
            .width(min: 100, ideal: 240)
            .customizationID("path")
            .disabledCustomizationBehavior(.visibility)

            TableColumn("Time", value: \.date) { record in
                Text(record.timeText)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .width(min: 86, ideal: 92, max: 108)
            .customizationID("time")

            TableColumn("Duration", value: \.sortableDuration) { record in
                Text(record.durationText)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .width(min: 54, ideal: 64, max: 84)
            .customizationID("duration")

            TableColumn("Size", value: \.responseSize) { record in
                Text(record.sizeText)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .width(min: 54, ideal: 64, max: 84)
            .customizationID("size")
        }
        .contextMenu(forSelectionType: RequestRecord.ID.self) { identifiers in
            if let record = device.record(withID: identifiers.first) {
                RequestMenu(record: record)
            }
        }
        .overlay {
            if records.isEmpty {
                EmptyRequestsView(device: device)
            }
        }
    }
}

/// The status code, colored like in the in-app UI.
struct StatusBadge: View {
    let record: RequestRecord

    var body: some View {
        Group {
            if record.state == .pending {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.7)
                    .frame(height: 14)
            } else {
                Text(record.statusText)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .foregroundStyle(.white)
                    .background(color, in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .help(helpText)
    }

    private var helpText: String {
        switch record.state {
        case .pending:
            return "Waiting for the response"
        case .failed:
            return record.item.errorDescription ?? "The request failed"
        default:
            return "\(record.statusCode) \(HTTPURLResponse.localizedString(forStatusCode: record.statusCode).capitalized)"
        }
    }

    private var color: Color {
        switch record.state {
        case .success: return .green
        case .redirect: return .mint
        case .httpError, .failed: return .red
        case .pending: return .gray
        }
    }
}

/// Copy and export actions on a request.
struct RequestMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let record: RequestRecord

    var body: some View {
        Button("Edit and Resend…") { model.editAndResend(record) }
        Button("Create Mock…") {
            model.createMock(from: record)
            openWindow(id: "mocks")
        }

        Divider()

        Button("Copy URL") { Pasteboard.copy(record.item.fullURL) }
        Button("Copy as cURL") { Pasteboard.copy(record.item.cURL) }

        Divider()

        Button("Copy Request Body") { Pasteboard.copy(BodyText.string(from: record.item.requestBodyData)) }
            .disabled(record.item.requestBodyData?.isEmpty ?? true)
        Button("Copy Response Body") { Pasteboard.copy(BodyText.string(from: record.item.responseBodyData)) }
            .disabled(record.item.responseBodyData?.isEmpty ?? true)

        Divider()

        Button("Save Response Body…") {
            BodyText.save(record.item.responseBodyData, name: "\(record.exportName)_response-body")
        }
        .disabled(record.item.responseBodyData?.isEmpty ?? true)
    }
}

/// What to show instead of an empty table.
private struct EmptyRequestsView: View {

    @Environment(AppModel.self) private var model
    let device: DeviceSession

    var body: some View {
        if !device.requests.isEmpty {
            ContentUnavailableView(
                "No Matching Request",
                systemImage: "line.3.horizontal.decrease.circle",
                description: Text("No request matches the current filters.")
            )
        } else {
            switch device.connection {
            case .connected:
                ContentUnavailableView(
                    "Waiting for Requests",
                    systemImage: "arrow.left.arrow.right",
                    description: Text("The requests of \(appName) show up here as they happen.")
                )
            case .connecting(let pairingCode):
                PairingView(device: device, pairingCode: pairingCode)
            case .disconnected:
                if device.isAvailable {
                    ContentUnavailableView {
                        Label("Not Connected", systemImage: "cable.connector")
                    } description: {
                        Text("Connect to receive the requests of \(appName).")
                    } actions: {
                        Button("Connect") { model.connect(device) }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    ContentUnavailableView(
                        "Offline",
                        systemImage: "wifi.slash",
                        description: Text("\(device.title) is not running \(appName) on this network anymore.")
                    )
                }
            }
        }
    }

    private var appName: String {
        device.appName.isEmpty ? "the app" : device.appName
    }
}

/// Shown while the device asks its user whether this Mac may receive the requests.
private struct PairingView: View {

    @Environment(AppModel.self) private var model
    let device: DeviceSession
    let pairingCode: String

    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
            Text("Allow the connection on \(device.title)")
                .font(.title3.weight(.semibold))
            Text(pairingCode)
                .font(.system(size: 40, weight: .semibold, design: .monospaced))
                .tracking(6)
                .textSelection(.enabled)
            Text("The device shows this code. Nothing to do if this Mac is already allowed.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Cancel") { model.disconnect(device) }
        }
        .padding(32)
        .frame(maxWidth: 420)
    }
}

/// Connection state on the left, counters on the right.
private struct StatusBar: View {

    @Environment(AppModel.self) private var model
    let device: DeviceSession
    let visibleCount: Int

    var body: some View {
        HStack(spacing: 8) {
            connection
            Spacer()
            Text(counters)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.bar)
    }

    @ViewBuilder
    private var connection: some View {
        switch device.connection {
        case .connected:
            Label("Connected", systemImage: "circle.fill")
                .foregroundStyle(.green)
                .labelStyle(DotLabelStyle())
            Button("Disconnect") { model.disconnect(device) }
                .buttonStyle(.link)
            Text(executionText)
                .foregroundStyle(.secondary)
                .help(runsRequests
                      ? "The app hands its requests over to this Mac, which performs them."
                      : "The app embeds a version of RCProxy that performs its requests itself. Mocks need RCProxy 4.1.")
        case .connecting(let pairingCode):
            ProgressView()
                .controlSize(.mini)
            Text("Waiting for \(device.title) — code \(pairingCode)")
                .foregroundStyle(.secondary)
        case .disconnected:
            Label(device.isAvailable ? "Not connected" : "Offline", systemImage: "circle.fill")
                .foregroundStyle(.secondary)
                .labelStyle(DotLabelStyle())
            if device.isAvailable {
                Button("Connect") { model.connect(device) }
                    .buttonStyle(.link)
            }
        }
    }

    private var runsRequests: Bool {
        device.handsRequestsOver
    }

    private var executionText: String {
        guard runsRequests else { return "· Watching only: mocks need RCProxy 4.1 in the app" }
        let count = model.mocks.activeRules.count
        return "· Requests run on this Mac" + (count > 0 ? " · \(count) mock rule\(count > 1 ? "s" : "")" : "")
    }

    private var counters: String {
        let total = device.requests.count
        var text = visibleCount == total ? "\(total) requests" : "\(visibleCount) of \(total) requests"
        if total == 1, visibleCount == 1 { text = "1 request" }
        let errors = device.errorCount
        if errors > 0 {
            text += " · \(errors) error\(errors > 1 ? "s" : "")"
        }
        return text
    }
}

private struct DotLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
                .font(.system(size: 6))
            configuration.title
        }
    }
}
