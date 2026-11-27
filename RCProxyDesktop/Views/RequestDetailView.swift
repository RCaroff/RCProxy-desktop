//
//  RequestDetailView.swift
//  RCProxy Desktop
//

import SwiftUI
import RCProxyCore

/// Everything about the selected request: query parameters, headers and bodies.
struct RequestDetailView: View {

    enum Side: String, CaseIterable, Identifiable {
        case request, response
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    enum Section: String, Identifiable {
        case headers, query, body
        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var model
    @AppStorage("detail.side") private var side: Side = .response
    @AppStorage("detail.requestSection") private var requestSection: Section = .headers
    @AppStorage("detail.responseSection") private var responseSection: Section = .body

    var body: some View {
        Group {
            if let record = model.selectedRecord {
                VStack(spacing: 0) {
                    RequestSummaryView(record: record)
                    Divider()
                    pickers(for: record)
                    Divider()
                    content(for: record)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ContentUnavailableView(
                    "No Request Selected",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text("Select a request to inspect its headers and bodies.")
                )
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let record = model.selectedRecord {
                    Button {
                        model.editAndResend(record)
                    } label: {
                        Label("Edit and Resend", systemImage: "arrow.clockwise")
                    }
                    .help("Edit the request and send it again from this Mac (⌘R)")

                    Button {
                        Pasteboard.copy(record.item.cURL)
                    } label: {
                        Label("Copy as cURL", systemImage: "terminal")
                    }
                    .help("Copy the request as a cURL command (⇧⌘C)")

                    ShareLink(item: record.item.cURL) {
                        Label("Share cURL", systemImage: "square.and.arrow.up")
                    }
                    .help("Share the cURL command")
                }
            }
        }
    }

    // MARK: Pickers

    private func pickers(for record: RequestRecord) -> some View {
        // Side by side when the column is wide enough, one above the other otherwise: never clipped.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                sidePicker
                sectionPicker(for: record)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 6) {
                sidePicker
                sectionPicker(for: record)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // The request has one more part than the response: measure again when the side changes.
        .id(side)
        .labelsHidden()
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var sidePicker: some View {
        Picker("Side", selection: $side) {
            ForEach(Side.allCases) { side in
                Text(side.title).tag(side)
            }
        }
        .pickerStyle(.segmented)
        .fixedSize()
    }

    private func sectionPicker(for record: RequestRecord) -> some View {
        Picker("Section", selection: sectionBinding) {
            ForEach(sections(for: record), id: \.section) { entry in
                Text(entry.title).tag(entry.section)
            }
        }
        .pickerStyle(.segmented)
        .fixedSize()
    }

    private var sectionBinding: Binding<Section> {
        Binding(
            get: { currentSection },
            set: { newValue in
                if side == .request {
                    requestSection = newValue
                } else {
                    responseSection = newValue
                }
            }
        )
    }

    private var currentSection: Section {
        switch side {
        case .request: return requestSection
        // A response has no query parameters.
        case .response: return responseSection == .query ? .body : responseSection
        }
    }

    private func sections(for record: RequestRecord) -> [(section: Section, title: String)] {
        let item = record.item
        switch side {
        case .request:
            return [
                (.headers, "Headers \(item.requestHeaders.count)"),
                (.query, "Query \(item.queryParameters.count)"),
                (.body, "Body")
            ]
        case .response:
            return [
                (.headers, "Headers \(item.responseHeaders.count)"),
                (.body, "Body")
            ]
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(for record: RequestRecord) -> some View {
        let item = record.item
        switch (side, currentSection) {
        case (.request, .headers):
            KeyValueList(
                pairs: item.requestHeaders.sortedPairs,
                emptyTitle: "No Request Headers"
            )
        case (.request, .query):
            KeyValueList(
                pairs: item.queryParameters.map { KeyValuePair(id: $0.id, name: $0.name, value: $0.value) },
                emptyTitle: "No Query Parameters"
            )
        case (.request, .body):
            BodyView(
                data: item.requestBodyData,
                contentType: item.requestHeaders.headerValue("Content-Type"),
                exportName: "\(record.exportName)_request-body",
                identity: "\(item.id)-request-\(item.requestBodyData?.count ?? 0)"
            )
        case (.response, .headers):
            if record.state == .pending {
                PendingResponseView()
            } else if record.state == .failed {
                FailedResponseView(record: record)
            } else {
                KeyValueList(
                    pairs: item.responseHeaders.sortedPairs,
                    emptyTitle: "No Response Headers"
                )
            }
        case (.response, _):
            if record.state == .pending {
                PendingResponseView()
            } else if record.state == .failed {
                FailedResponseView(record: record)
            } else {
                BodyView(
                    data: item.responseBodyData,
                    contentType: item.responseHeaders.headerValue("Content-Type"),
                    exportName: "\(record.exportName)_response-body",
                    identity: "\(item.id)-response-\(item.responseBodyData?.count ?? 0)"
                )
            }
        }
    }
}

/// Method, status, URL and timing of the request.
private struct RequestSummaryView: View {
    let record: RequestRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(record.method)
                    .font(.system(.body, design: .monospaced).weight(.semibold))
                StatusBadge(record: record)
                Spacer()
                Text(details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Text(record.item.fullURL)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let error = record.item.errorDescription {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            if let note = record.note {
                Label(note.explanation, systemImage: note.symbolName)
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }
        }
        .padding(12)
    }

    private var details: String {
        var parts = [Formatters.dateTime.string(from: record.date)]
        if !record.durationText.isEmpty { parts.append(record.durationText) }
        if !record.sizeText.isEmpty { parts.append(record.sizeText) }
        return parts.joined(separator: " · ")
    }
}

private struct PendingResponseView: View {
    var body: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text("Waiting for the response…")
                .foregroundStyle(.secondary)
        }
    }
}

private struct FailedResponseView: View {
    let record: RequestRecord

    var body: some View {
        ContentUnavailableView {
            Label("No Response", systemImage: "exclamationmark.triangle")
        } description: {
            Text(record.item.errorDescription ?? "The request failed before any response was received.")
        }
    }
}
