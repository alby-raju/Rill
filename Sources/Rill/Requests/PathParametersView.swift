import RillCore
import SwiftUI

struct RequestParametersView: View {
    @Binding var request: RequestDraft
    @EnvironmentObject private var store: WorkbenchStore
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let fields = request.pathParameters, !fields.isEmpty {
                Text("Path parameters").font(.headline).padding(.horizontal, 16)
                ScrollView {
                    LazyVStack {
                        ForEach(fields) { field in
                            let row = Binding<Field>(
                                get: {
                                    request.pathParameters?.first { $0.id == field.id } ?? field
                                },
                                set: { value in
                                    if let i = request.pathParameters?.firstIndex(where: {
                                        $0.id == field.id
                                    }) {
                                        request.pathParameters?[i] = value
                                    }
                                })
                            HStack {
                                Toggle("Enabled", isOn: row.enabled).labelsHidden()
                                TextField(
                                    "Segment",
                                    text: Binding(
                                        get: { row.wrappedValue.name },
                                        set: { name in
                                            guard !name.isEmpty else { return }
                                            store.attempt {
                                                var edited = request
                                                try RequestPathParameters.rename(
                                                    row.wrappedValue.name, to: name, in: &edited)
                                                request = edited
                                            }
                                        }))
                                TextField("Value or {{variable}}", text: row.value)
                            }.textFieldStyle(RillTextFieldStyle())
                        }
                    }.padding(.horizontal, 16)
                }.frame(maxHeight: 130)
                Divider()
                Text("Query parameters").font(.headline).padding(.horizontal, 16)
            } else {
                Text(
                    "Use /:name in the URL to add a path parameter. Escape a literal colon with /\\:."
                )
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16)
            }
            FieldEditor(fields: $request.parameters, noun: "parameter")
        }
    }
}

struct TextFileControl: View {
    @Binding var name: String?
    @Binding var value: String
    @ViewState private var failed = false
    var body: some View {
        Menu {
            Button("Read local text into this field…") {
                let panel = NSOpenPanel()
                panel.message =
                    "The UTF-8 contents will become part of the request and may be stored as plain text."
                guard panel.runModal() == .OK, let url = panel.url else { return }
                let original = value
                let placeholder = name
                Task {
                    do {
                        let data = try await Task.detached {
                            try BoundedFileInput.read(url, limit: 1024 * 1024)
                        }.value
                        guard let text = String(data: data, encoding: .utf8), !text.contains("\0"),
                            original == value, placeholder == name
                        else {
                            failed = true
                            return
                        }
                        value = text
                        name = nil
                    } catch { failed = true }
                }
            }
            if name != nil { Button("Use entered text instead") { name = nil } }
        } label: {
            Label(
                name == nil ? "Insert file" : "Reselect file",
                systemImage: name == nil ? "doc" : "exclamationmark.triangle")
        }
        .help(name.map { "Choose a local replacement for " + $0 } ?? "Insert UTF-8 text")
        .alert("Could not load text", isPresented: $failed) {
            Button("OK") {}
        } message: {
            Text(
                "Choose a UTF-8 file up to 1 MiB. The field must stay unchanged while the file loads."
            )
        }
    }
}
