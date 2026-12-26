import RillCore
import SwiftUI

struct RequestParametersView: View {
    @Binding var request: RequestDraft
    var body: some View {
        FieldEditor(fields: $request.parameters, noun: "parameter", pathRequest: $request)
    }
}

struct PathParameterFields: View {
    @Binding var request: RequestDraft
    let keyColumn: CGFloat
    var narrow = false
    @EnvironmentObject private var store: WorkbenchStore
    var body: some View {
        let layout =
            narrow
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))
        VStack(alignment: .leading, spacing: RillSpacing.controls) {
            heading("Path parameters", icon: "point.topleft.down.to.point.bottomright.curvepath")
            if let fields = request.pathParameters, !fields.isEmpty {
                LazyVStack(spacing: RillSpacing.controls) {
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
                        layout {
                            HStack(spacing: 4) {
                                Toggle("Enable path parameter \(field.name)", isOn: row.enabled)
                                    .toggleStyle(RillCheckboxStyle(iconOnly: true))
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
                                        })
                                )
                                .frame(width: narrow ? nil : keyColumn)
                            }
                            TextField("Value or {{variable}}", text: row.value)
                                .padding(.leading, narrow ? 26 : 0)
                        }.font(.system(.callout, design: .monospaced))
                    }
                }
            } else {
                Text(
                    #"Add `/:name` to the URL path to create a field here. Use `/\:` for a literal colon."#
                )
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 26)
            }
            Divider().padding(.vertical, RillSpacing.controls)
            heading("Query parameters", icon: "list.bullet")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func heading(_ title: String, icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(RillPalette.accent).frame(width: 22)
                .accessibilityHidden(true)
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
        }
    }
}

struct TextFileControl: View {
    @Binding var name: String?
    @Binding var value: String
    @ViewState private var failed = false
    var body: some View {
        RillMenu {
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
                systemImage: name == nil ? "doc" : "exclamationmark.triangle"
            )
            .foregroundStyle(name == nil ? Color.secondary : Color.orange)
        }
        .rillMenu(size: .compact)
        .accessibilityLabel(name == nil ? "Insert file" : "Reselect file")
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
