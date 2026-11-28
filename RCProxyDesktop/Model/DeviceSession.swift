//
//  DeviceSession.swift
//  RCProxy Desktop
//

import Foundation
import Observation
import RCProxyCore

/// An app embedding RCProxy, and the requests it sent since RCProxy Desktop was launched.
@MainActor
@Observable
final class DeviceSession: Identifiable {

    enum Connection: Equatable {
        case disconnected
        /// Waiting for the device to accept. The code is displayed on both sides.
        case connecting(pairingCode: String)
        case connected
    }

    /// Stable identifier of the app installation.
    let id: String
    var name: String
    var appName: String
    var systemName: String
    var model: String
    /// Full description, received once connected.
    var info: RemoteDeviceInfo?

    /// `true` while the app is running and visible on the local network.
    var isAvailable = false
    var connection: Connection = .disconnected

    /// Chronological order: the oldest request comes first.
    private(set) var requests: [RequestRecord] = []
    private var indexByID: [String: Int] = [:]
    /// What this Mac did to some requests. A note may arrive before or after its request.
    private var notes: [String: RecordNote] = [:]

    init(id: String, name: String, appName: String, systemName: String, model: String) {
        self.id = id
        self.name = name
        self.appName = appName
        self.systemName = systemName
        self.model = model
    }

    var isConnected: Bool { connection == .connected }

    var title: String {
        name.isEmpty ? (appName.isEmpty ? "Unknown device" : appName) : name
    }

    var subtitle: String {
        var parts: [String] = []
        if !appName.isEmpty { parts.append(appName) }
        if let info {
            parts.append("\(info.systemName) \(info.systemVersion)")
        } else if !systemName.isEmpty {
            parts.append(systemName)
        }
        return parts.joined(separator: " · ")
    }

    var symbolName: String {
        let kind = (info?.model ?? model).lowercased()
        if kind.contains("tv") { return "appletv" }
        if kind.contains("ipad") { return "ipad" }
        if kind.contains("iphone") || kind.contains("ipod") { return "iphone" }
        if kind.contains("vision") { return "visionpro" }
        if kind.contains("mac") { return "macbook" }
        return systemName.lowercased().contains("tv") ? "appletv" : "iphone"
    }

    var errorCount: Int {
        requests.reduce(0) { $0 + ($1.item.isCompleted && $1.item.isError ? 1 : 0) }
    }

    func record(withID id: String?) -> RequestRecord? {
        guard let id, let index = indexByID[id], requests.indices.contains(index) else { return nil }
        return requests[index]
    }

    /// Adds a request, or replaces the previous state of a known request.
    func upsert(_ item: RequestItem, limit: Int) {
        let record = RequestRecord(item, note: notes[item.id])
        if let index = indexByID[item.id], requests.indices.contains(index) {
            requests[index] = record
            return
        }

        // Requests usually arrive in chronological order; history sent on connection may not.
        if let last = requests.last, last.date > record.date {
            let position = requests.firstIndex { $0.date > record.date } ?? requests.endIndex
            requests.insert(record, at: position)
            rebuildIndex()
        } else {
            requests.append(record)
            indexByID[item.id] = requests.count - 1
        }

        if requests.count > limit {
            requests.removeFirst(requests.count - limit)
            rebuildIndex()
            // Forget the notes of the requests that are gone.
            if notes.count > limit {
                notes = notes.filter { indexByID[$0.key] != nil }
            }
        }
    }

    /// Apps embedding RCProxy 4.1 or later hand their requests over to this Mac.
    var handsRequestsOver: Bool {
        guard let version = info?.libraryVersion else { return true }
        return version.compare("4.1", options: .numeric) != .orderedAscending
    }

    func note(for id: String) -> RecordNote? {
        notes[id]
    }

    /// Remembers what this Mac did to a request, and shows it if the request is already listed.
    func setNote(_ note: RecordNote, for id: String) {
        notes[id] = note
        if let index = indexByID[id], requests.indices.contains(index) {
            requests[index] = RequestRecord(requests[index].item, note: note)
        }
    }

    func clear() {
        requests.removeAll()
        indexByID.removeAll()
        notes.removeAll()
    }

    private func rebuildIndex() {
        indexByID = Dictionary(uniqueKeysWithValues: requests.enumerated().map { ($1.id, $0) })
    }
}
