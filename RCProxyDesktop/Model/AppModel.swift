//
//  AppModel.swift
//  RCProxy Desktop
//

import AppKit
import Foundation
import Observation
import RCProxyCore

/// The state of the app: the devices, their requests, and what is selected.
@MainActor
@Observable
final class AppModel {

    // MARK: State

    private(set) var devices: [DeviceSession] = []
    var selectedDeviceID: String? {
        didSet {
            if selectedDeviceID != oldValue { selectedRequestID = nil }
        }
    }
    var selectedRequestID: String?

    var searchText = ""
    var statusFilter: StatusFilter = .all
    var sortOrder: [KeyPathComparator<RequestRecord>] = [KeyPathComparator(\.date, order: .reverse)]

    /// Set when the local network cannot be browsed.
    private(set) var browsingError: String?

    /// The rules that modify or answer the requests of the apps.
    let mocks: MockStore

    /// The request being edited in the "Edit and Resend" sheet.
    var draft: RequestDraft?

    // MARK: Dependencies

    @ObservationIgnored private let browser: RemoteBrowser
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    @ObservationIgnored private let engine: ExecutionEngine
    /// The requests of the apps being performed, by request identifier.
    @ObservationIgnored private var executions: [String: Task<Void, Never>] = [:]

    private enum Key {
        static let viewerID = "viewerID"
        static let autoConnect = "autoConnectDeviceIDs"
        static let maxRequests = "maxRequestsPerDevice"
        static let autoConnectNewDevices = "autoConnectNewDevices"
        static let demo = "demo"
    }

    static let defaultMaxRequests = 1000

    /// - parameter mocksDirectory: Where the configuration of the mocks lives. `nil`: the folder of the app.
    init(defaults: UserDefaults = .standard, engine: ExecutionEngine = ExecutionEngine(), mocksDirectory: URL? = nil) {
        self.defaults = defaults
        self.engine = engine
        mocks = MockStore(defaults: defaults, directory: mocksDirectory)

        let viewerID: String
        if let existing = defaults.string(forKey: Key.viewerID) {
            viewerID = existing
        } else {
            viewerID = UUID().uuidString
            defaults.set(viewerID, forKey: Key.viewerID)
        }
        browser = RemoteBrowser(
            viewerID: viewerID,
            viewerName: Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        )
        // Once connected, the apps hand their requests over to this Mac: that is what lets it mock them.
        // Apps embedding RCProxy 4.0 ignore this and keep performing their requests themselves.
        browser.setExecutesRequests(true)
    }

    /// Starts looking for devices. Safe to call several times.
    func start() {
        guard eventsTask == nil else { return }
        // Unit tests are hosted by the app: leave the network alone while they run.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        if defaults.bool(forKey: Key.demo) {
            // `-demo YES`: sample content, and no network access at all.
            if devices.isEmpty { loadDemoData() }
            return
        }
        let events = browser.events
        eventsTask = Task { [weak self] in
            for await event in events {
                self?.handle(event)
            }
        }
        browser.start()
    }

    // MARK: Derived state

    var selectedDevice: DeviceSession? {
        devices.first { $0.id == selectedDeviceID }
    }

    var selectedRecord: RequestRecord? {
        selectedDevice?.record(withID: selectedRequestID)
    }

    /// The requests of the selected device, filtered and sorted for the table.
    var visibleRecords: [RequestRecord] {
        guard let device = selectedDevice else { return [] }
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        let filter = statusFilter
        let filtered = device.requests.filter { record in
            filter.matches(record) && (query.isEmpty || record.searchableText.contains(query))
        }
        return filtered.sorted(using: sortOrder)
    }

    var maxRequestsPerDevice: Int {
        let stored = defaults.integer(forKey: Key.maxRequests)
        return stored > 0 ? stored : Self.defaultMaxRequests
    }

    // MARK: Actions

    func connect(_ device: DeviceSession) {
        guard device.isAvailable, device.connection == .disconnected else { return }
        let code = String(format: "%04d", Int.random(in: 0...9999))
        device.connection = .connecting(pairingCode: code)
        setAutoConnect(true, for: device)
        browser.connect(toDeviceWithID: device.id, pairingCode: code)
    }

    func disconnect(_ device: DeviceSession) {
        setAutoConnect(false, for: device)
        device.connection = .disconnected
        browser.disconnect(fromDeviceWithID: device.id)
    }

    func toggleConnection(_ device: DeviceSession) {
        if device.connection == .disconnected {
            connect(device)
        } else {
            disconnect(device)
        }
    }

    func clear(_ device: DeviceSession) {
        device.clear()
        if device.id == selectedDeviceID {
            selectedRequestID = nil
        }
    }

    func clearSelectedDevice() {
        if let device = selectedDevice {
            clear(device)
        }
    }

    /// Forgets a device that is not around anymore.
    func remove(_ device: DeviceSession) {
        guard !device.isAvailable else { return }
        devices.removeAll { $0.id == device.id }
        if selectedDeviceID == device.id {
            selectedDeviceID = devices.first?.id
        }
    }

    // MARK: Edit and resend

    /// Opens the editor on a copy of a request.
    func editAndResend(_ record: RequestRecord) {
        guard let device = selectedDevice else { return }
        draft = RequestDraft(resending: record.item, deviceID: device.id)
    }

    /// Sends an edited request from this Mac, and lists it with the requests of the device.
    /// Mocks do not apply: the point is to reach the server.
    @discardableResult
    func send(_ draft: RequestDraft) -> Task<Void, Never>? {
        guard draft.problem == nil, let device = devices.first(where: { $0.id == draft.deviceID }) else { return nil }
        let id = "resent-\(UUID().uuidString)"
        let request = draft.makeRequest(id: id)
        let start = Date()
        let item = RequestItem(
            id: id, date: start, fullURL: request.url, method: request.method,
            requestHeaders: request.headers, requestBodyData: request.body, cURL: request.cURL
        )
        device.setNote(.replay, for: id)
        device.upsert(item, limit: maxRequestsPerDevice)
        selectedDeviceID = device.id
        selectedRequestID = id

        let sent = item
        return Task { [engine] in
            let result = await engine.perform(request)
            var item = sent
            item.duration = Date().timeIntervalSince(start)
            item.statusCode = result.statusCode
            item.responseHeaders = result.headers
            item.responseBodyData = result.isFailure ? nil : result.body
            item.errorDescription = result.isFailure ? (result.errorDescription ?? "No HTTP response") : nil
            device.upsert(item, limit: maxRequestsPerDevice)
        }
    }

    // MARK: Mocks

    /// Adds a mock answering what a request received, and selects it for editing.
    func createMock(from record: RequestRecord) {
        mocks.addMock(from: record.item)
    }

    // MARK: Delegated requests

    /// An app handed a request over: perform it, or let a rule modify or answer it, then send the result back.
    private func execute(_ request: RemoteExecutionRequest, deviceID: String) {
        let rules = mocks.activeRules
        let bodies = mocks.bodies
        executions[request.id] = Task { [engine, browser] in
            let outcome = await engine.run(request, rules: rules, bodies: bodies)
            executions[request.id] = nil
            guard !Task.isCancelled else { return }
            browser.respond(outcome.result, toDeviceWithID: deviceID)
            if let note = outcome.note {
                devices.first { $0.id == deviceID }?.setNote(note, for: request.id)
            }
        }
    }

    /// What the first active rule matching a request does to it, as the execution engine would apply it.
    func noteFromActiveRules(for item: RequestItem) -> RecordNote? {
        guard let rule = mocks.activeRules.first(where: { $0.matches(url: item.fullURL, method: item.method) }) else { return nil }
        if rule.mocksResponse {
            return .mocked(rule: rule.displayName)
        }
        let request = RemoteExecutionRequest(id: item.id, url: item.fullURL, method: item.method)
        let sentTo = rule.applied(to: request).url
        return .modified(rule: rule.displayName, sentTo: sentTo == item.fullURL ? nil : sentTo)
    }

    func connectsAutomatically(_ device: DeviceSession) -> Bool {
        autoConnectIDs.contains(device.id)
    }

    func setAutoConnect(_ enabled: Bool, for device: DeviceSession) {
        var identifiers = autoConnectIDs
        if enabled {
            identifiers.insert(device.id)
        } else {
            identifiers.remove(device.id)
        }
        defaults.set(Array(identifiers).sorted(), forKey: Key.autoConnect)
    }

    private var autoConnectIDs: Set<String> {
        Set(defaults.stringArray(forKey: Key.autoConnect) ?? [])
    }

    // MARK: Events

    /// Internal so that tests can replay events without any network.
    func handle(_ event: RemoteBrowser.Event) {
        switch event {
        case .deviceFound(let found):
            browsingError = nil
            let isNew = !devices.contains { $0.id == found.id }
            let device = session(for: found)
            device.isAvailable = true
            if selectedDeviceID == nil {
                selectedDeviceID = device.id
            }
            // The app was relaunched: the previous connection is gone.
            if device.connection != .disconnected {
                device.connection = .disconnected
            }
            if connectsAutomatically(device) || (isNew && defaults.bool(forKey: Key.autoConnectNewDevices)) {
                connect(device)
            }

        case .deviceLost(let deviceID):
            guard let device = devices.first(where: { $0.id == deviceID }) else { return }
            device.isAvailable = false
            device.connection = .disconnected
            if device.requests.isEmpty {
                remove(device)
            }

        case .connecting:
            break

        case .connected(let deviceID):
            devices.first { $0.id == deviceID }?.connection = .connected

        case .disconnected(let deviceID):
            devices.first { $0.id == deviceID }?.connection = .disconnected

        case .deviceInfo(let info, let deviceID):
            guard let device = devices.first(where: { $0.id == deviceID }) else { return }
            device.info = info
            device.name = info.name
            device.appName = info.appName
            device.systemName = info.systemName
            device.model = info.model

        case .request(let item, let deviceID):
            guard let device = devices.first(where: { $0.id == deviceID }) else { return }
            // A request this Mac did not run in this session (sent again after a relaunch of RCProxy
            // Desktop, for instance): the active rules tell what was done to it.
            if device.handsRequestsOver, device.note(for: item.id) == nil, let note = noteFromActiveRules(for: item) {
                device.setNote(note, for: item.id)
            }
            device.upsert(item, limit: maxRequestsPerDevice)

        case .execute(let request, let deviceID):
            execute(request, deviceID: deviceID)

        case .cancelExecution(let id, _):
            executions.removeValue(forKey: id)?.cancel()

        case .browsingFailed(let message):
            browsingError = message
        }
    }

    /// Adds a device as if it had been found, connected, and had sent `requests`.
    func handleDemo(_ found: RemoteBrowser.Device, info: RemoteDeviceInfo?, requests: [RequestItem]) {
        let device = session(for: found)
        device.isAvailable = true
        if let info {
            device.info = info
            device.connection = .connected
        }
        for item in requests {
            device.upsert(item, limit: maxRequestsPerDevice)
        }
    }

    private func session(for found: RemoteBrowser.Device) -> DeviceSession {
        if let existing = devices.first(where: { $0.id == found.id }) {
            existing.name = found.name
            if !found.appName.isEmpty { existing.appName = found.appName }
            if !found.systemName.isEmpty { existing.systemName = found.systemName }
            if !found.model.isEmpty { existing.model = found.model }
            return existing
        }
        let device = DeviceSession(
            id: found.id,
            name: found.name,
            appName: found.appName,
            systemName: found.systemName,
            model: found.model
        )
        devices.append(device)
        return device
    }
}
