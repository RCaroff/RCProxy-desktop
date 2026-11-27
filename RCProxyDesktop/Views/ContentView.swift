//
//  ContentView.swift
//  RCProxy Desktop
//

import SwiftUI

/// Devices on the left, their requests in the middle, the selected request on the right.
struct ContentView: View {

    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 250, max: 340)
        } content: {
            RequestsView()
                .navigationSplitViewColumnWidth(min: 420, ideal: 720)
        } detail: {
            RequestDetailView()
                .navigationSplitViewColumnWidth(min: 380, ideal: 470)
        }
        .sheet(item: $model.draft) { draft in
            RequestComposerView(draft: draft)
        }
    }
}
