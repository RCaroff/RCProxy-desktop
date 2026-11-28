//
//  ContentView.swift
//  RCProxy Desktop
//

import SwiftUI

/// Where the detail of the selected request goes: beside the requests, or under them.
enum RequestsLayout: String, CaseIterable, Identifiable {
    case sideBySide, stacked

    static let storageKey = "requests.layout"

    var id: String { rawValue }

    var title: String {
        self == .sideBySide ? "Detail Beside the Requests" : "Detail Below the Requests"
    }

    var systemImage: String {
        self == .sideBySide ? "rectangle.split.2x1" : "rectangle.split.1x2"
    }

    var toggled: RequestsLayout {
        self == .sideBySide ? .stacked : .sideBySide
    }
}

/// Devices on the left, then their requests and the selected request: side by side, or the list above
/// the detail (handy for long URLs and wide bodies).
struct ContentView: View {

    @Environment(AppModel.self) private var model
    @AppStorage(RequestsLayout.storageKey) private var layout: RequestsLayout = .sideBySide

    var body: some View {
        @Bindable var model = model

        Group {
            switch layout {
            case .sideBySide:
                NavigationSplitView {
                    sidebar
                } content: {
                    RequestsView()
                        .navigationSplitViewColumnWidth(min: 420, ideal: 720)
                } detail: {
                    RequestDetailView()
                        .navigationSplitViewColumnWidth(min: 380, ideal: 470)
                }
            case .stacked:
                NavigationSplitView {
                    sidebar
                } detail: {
                    // A free splitter between the two, like the side by side columns.
                    VSplitView {
                        RequestsView()
                            .frame(maxWidth: .infinity, minHeight: 160, idealHeight: 340, maxHeight: .infinity)
                        RequestDetailView()
                            .frame(maxWidth: .infinity, minHeight: 220, maxHeight: .infinity)
                    }
                    .frame(minWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .sheet(item: $model.draft) { draft in
            RequestComposerView(draft: draft)
        }
    }

    private var sidebar: some View {
        SidebarView()
            .navigationSplitViewColumnWidth(min: 210, ideal: 250, max: 340)
    }
}

/// The two layouts, as a segmented control of the toolbar.
struct RequestsLayoutPicker: View {
    @AppStorage(RequestsLayout.storageKey) private var layout: RequestsLayout = .sideBySide

    var body: some View {
        Picker("Layout", selection: $layout) {
            ForEach(RequestsLayout.allCases) { option in
                Label(option.title, systemImage: option.systemImage).tag(option)
            }
        }
        .pickerStyle(.segmented)
        .labelStyle(.iconOnly)
        .help("The detail beside the requests, or below them (⌥⌘L)")
    }
}
