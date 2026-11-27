//
//  HeaderFieldsEditor.swift
//  RCProxy Desktop
//

import SwiftUI

/// Edits a list of headers: one line per header, name on the left, value on the right.
struct HeaderFieldsEditor: View {
    @Binding var fields: [HeaderField]
    var valuePrompt = "Value"

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach($fields) { $field in
                HStack(spacing: 6) {
                    TextField("Name", text: $field.name, prompt: Text("Name"))
                        .frame(width: 190)
                    TextField("Value", text: $field.value, prompt: Text(valuePrompt))
                    Button {
                        fields.removeAll { $0.id == field.id }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove this header")
                }
            }
            Button {
                fields.append(HeaderField())
            } label: {
                Label("Add Header", systemImage: "plus")
            }
            .buttonStyle(.borderless)
            .padding(.top, fields.isEmpty ? 0 : 2)
        }
        .textFieldStyle(.roundedBorder)
        .font(.system(size: 12, design: .monospaced))
        .labelsHidden()
        .autocorrectionDisabled()
        .multilineTextAlignment(.leading)
    }
}
