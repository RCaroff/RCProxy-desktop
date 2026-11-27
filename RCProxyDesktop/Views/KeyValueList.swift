//
//  KeyValueList.swift
//  RCProxy Desktop
//

import SwiftUI

struct KeyValuePair: Identifiable, Sendable {
    let id: String
    let name: String
    let value: String
}

extension [String: String] {
    /// The entries sorted by name, ignoring case.
    var sortedPairs: [KeyValuePair] {
        sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { KeyValuePair(id: $0.key, name: $0.key, value: $0.value) }
    }
}

/// Headers or query parameters: names on the left, values on the right. Values can be selected,
/// and each line can be copied from its contextual menu.
struct KeyValueList: View {
    let pairs: [KeyValuePair]
    let emptyTitle: String

    var body: some View {
        if pairs.isEmpty {
            ContentUnavailableView(emptyTitle, systemImage: "tray")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(pairs.enumerated()), id: \.element.id) { position, pair in
                        row(pair)
                            .background(position.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.035))
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func row(_ pair: KeyValuePair) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(pair.name)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(width: 170, alignment: .trailing)
                .help(pair.name)

            Text(pair.value.isEmpty ? " " : pair.value)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Copy Value") { Pasteboard.copy(pair.value) }
            Button("Copy Name") { Pasteboard.copy(pair.name) }
            Button("Copy Name and Value") { Pasteboard.copy("\(pair.name): \(pair.value)") }
        }
    }
}
