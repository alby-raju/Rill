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
            RequestFieldHeading(
                title: "Path parameters", icon: "point.topleft.down.to.point.bottomright.curvepath")
            if let fields = request.pathParameters, !fields.isEmpty {
                if !narrow {
                    RequestFieldColumns(key: "Segment", keyWidth: keyColumn)
                }
                let variables = InputSuggestions.variables(in: store.environment)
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
                            HStack(spacing: 4) {
                                if !narrow { Divider().frame(height: 18).padding(.trailing, 6) }
                                SuggestedField(
                                    placeholder: "Value or {{variable}}", text: row.value,
                                    variables: variables)
                                FieldSuggestions(
                                    title: "Insert variable", icon: "curlybraces",
                                    selection: row.value, items: [], variables: variables
                                ).help("Insert variable")
                            }.padding(.leading, narrow ? 26 : 0)
                        }.modifier(RequestFieldRow(grouped: true, enabled: field.enabled))
                    }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        Text("Add")
                        Button("/:name", action: appendPathSegment)
                            .buttonStyle(RillInlineButtonStyle(radius: 5))
                            .font(.system(.callout, design: .monospaced))
                            .foregroundStyle(RillPalette.info).padding(.horizontal, 5).padding(
                                .vertical, 2
                            )
                            .background(
                                RillPalette.info.opacity(0.1), in: RoundedRectangle(cornerRadius: 5)
                            )
                            .help("Add a path segment").accessibilityLabel("Add a path segment")
                        Text(
                            #"to the URL path to create a field here. Use `/\:` for a literal colon."#
                        )
                    }.fixedSize()
                    VStack(alignment: .leading, spacing: 4) {
                        Button("Add /:name to the URL path", action: appendPathSegment)
                            .buttonStyle(RillInlineButtonStyle()).foregroundStyle(RillPalette.info)
                        Text(#"Use `/\:` for a literal colon."#)
                    }
                }.font(.callout).foregroundStyle(.secondary).padding(.leading, 26)
            }
            Divider().padding(.vertical, RillSpacing.controls)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func appendPathSegment() {
        var edited = request
        let url = edited.url
        let end = url.firstIndex { $0 == "?" || $0 == "#" } ?? url.endIndex
        let base = url[..<end]
        guard !base.hasSuffix("://") else {
            store.error = "Enter a host before adding a path parameter."
            return
        }
        edited.url = String(base) + (base.hasSuffix("/") ? ":name" : "/:name") + url[end...]
        RequestPathParameters.synchronize(&edited)
        request = edited
    }
}

struct RequestFieldHeading: View {
    let title: String
    let icon: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(RillPalette.info).frame(width: 22)
                .accessibilityHidden(true)
            Text(title).font(.headline).accessibilityAddTraits(.isHeader).rillExplain(title)
        }.fixedSize()
    }
}

struct RequestFieldColumns: View {
    let key: String
    let keyWidth: CGFloat

    var body: some View {
        HStack(spacing: 15) {
            Text(key).frame(width: keyWidth, alignment: .leading)
            Text("Value")
        }
        .font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.leading, 34)
    }
}

struct RequestFieldRow: ViewModifier {
    let grouped: Bool
    let enabled: Bool
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        if grouped {
            content.textFieldStyle(.plain)
                .font(.system(.callout, design: .monospaced))
                .padding(.horizontal, 8).padding(.vertical, 5)
                .frame(minHeight: 38)
                .focused($focused)
                .modifier(RillFieldSurface(focused: focused, radius: 9))
                .opacity(enabled ? 1 : 0.68)
        } else {
            content.textFieldStyle(RillTextFieldStyle()).font(
                .system(size: 12, design: .monospaced))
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
        .sheet(isPresented: $failed) {
            RillNoticeDialog(
                title: "Couldn’t load text",
                message:
                    "Choose a UTF-8 file up to 1 MiB. The field must stay unchanged while the file loads.",
                dismiss: { failed = false })
        }
    }
}
