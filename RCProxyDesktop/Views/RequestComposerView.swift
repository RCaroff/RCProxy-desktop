//
//  RequestComposerView.swift
//  RCProxy Desktop
//

import SwiftUI

/// "Edit and Resend": a copy of a request, to change and send again from this Mac.
struct RequestComposerView: View {

    private enum Part: String, CaseIterable, Identifiable {
        case headers, body
        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var draft: RequestDraft
    @State private var part: Part = .headers

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit and Resend")
                .font(.headline)

            HStack(spacing: 8) {
                Picker("Method", selection: $draft.method) {
                    ForEach(methods, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .fixedSize()

                TextField("URL", text: $draft.url, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .autocorrectionDisabled()
            }

            Picker("Part", selection: $part) {
                Text("Headers \(draft.headers.count)").tag(Part.headers)
                Text("Body").tag(Part.body)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Group {
                switch part {
                case .headers:
                    ScrollView {
                        HeaderFieldsEditor(fields: $draft.headers)
                            .padding(.trailing, 8)
                    }
                case .body:
                    if let binary = draft.binaryBody {
                        ContentUnavailableView {
                            Label("Binary Body", systemImage: "doc.zipper")
                        } description: {
                            Text("\(Formatters.byteCount(binary.count)) that cannot be edited as text. It is sent as it is.")
                        } actions: {
                            Button("Remove Body") { draft.binaryBody = nil }
                        }
                    } else {
                        // Same view as the bodies of the requests: colors, line numbers, and the tree to check the JSON.
                        BodyView(text: $draft.body, exportName: "request-body", identity: draft.id.uuidString)
                            .background(Color(nsColor: .textBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HStack(spacing: 8) {
                Text(draft.problem ?? "Sent from this Mac, not by the app. Mocks do not apply.")
                    .font(.caption)
                    .foregroundStyle(draft.problem == nil ? Color.secondary : Color.red)
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Send") {
                    model.send(draft)
                    dismiss()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(draft.problem != nil)
                .help("Send the request (⌘↩)")
            }
        }
        .padding(16)
        .frame(minWidth: 640, idealWidth: 760, minHeight: 440, idealHeight: 560)
    }

    private var methods: [String] {
        RequestDraft.commonMethods.contains(draft.method) ? RequestDraft.commonMethods : [draft.method] + RequestDraft.commonMethods
    }
}
