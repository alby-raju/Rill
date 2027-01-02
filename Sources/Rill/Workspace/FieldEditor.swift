import AppKit
import RillCore
import SwiftUI

struct FieldEditor: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.rillControlAccent) private var controlAccent
    @Binding var fields: [Field]
    var noun: String
    var highlight: UUID?
    var pathRequest: Binding<RequestDraft>?
    var requestHeaders = false
    private var requestRow: Bool { pathRequest != nil || requestHeaders || noun == "form field" }
    @FocusState private var editingKey: UUID?

    private func appendField() {
        let field = Field()
        fields.append(field)
        if requestRow { editingKey = field.id }
    }
    private var addField: some View {
        Button("Add \(noun)", systemImage: "plus", action: appendField)
            .buttonStyle(RillButtonStyle(size: .compact))
    }
    var body: some View {
        GeometryReader { viewport in editor(width: viewport.size.width) }
    }

    private func editor(width: CGFloat) -> some View {
        let narrow = width < (noun == "form field" ? 560 : requestRow ? 500 : 470)
        let layout =
            narrow
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))
        // Variable rows need room for both the URL and the extra masking button.
        let keyFraction: CGFloat = noun == "variable" ? 0.27 : 0.34
        let keyWidth = min(280, max(76, (width - 2 * RillSpacing.section) * keyFraction))
        // The path rows have no key menu. Keep the start of both value columns aligned.
        let keyColumn = keyWidth + RillControlSize.compactIcon.height + 4
        let headers = noun == "header"
        let protected =
            noun == "variable"
            ? SharedVariables.maskedNames(in: store.workspace.environments) : []
        // An empty table has no completion fields. Defer the workspace scan
        // until a row can actually use a suggestion.
        let names =
            fields.isEmpty
            ? []
            : InputSuggestions.keys(
                prefix: "", headers: headers, workspace: store.workspace,
                drafts: headers ? store.editor.drafts : [],
                excludingRequest: requestHeaders || pathRequest != nil ? store.selection : nil)
        let variables = fields.isEmpty ? [] : InputSuggestions.variables(in: store.environment)
        let baseURL = store.editorLinkBase
        return ScrollViewReader { proxy in
            RillScrollView {
                VStack(alignment: .leading, spacing: RillSpacing.controls) {
                    if let pathRequest {
                        PathParameterFields(
                            request: pathRequest, keyColumn: keyColumn, narrow: narrow)
                    }
                    if pathRequest != nil || requestHeaders {
                        HStack(spacing: 12) {
                            RequestFieldHeading(
                                title: requestHeaders ? "Request headers" : "Query parameters",
                                icon: requestHeaders ? "list.bullet.indent" : "list.bullet")
                            addField
                            if requestHeaders {
                                Spacer(minLength: 0)
                                Button {
                                    store.showEnvironments = true
                                } label: {
                                    ViewThatFits(in: .horizontal) {
                                        Label("Variables", systemImage: "curlybraces").fixedSize()
                                        Image(systemName: "curlybraces")
                                    }
                                }
                                .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                                .help("Manage environment variables").accessibilityLabel(
                                    "Manage environment variables")
                            }
                        }
                    }
                    if !narrow && !fields.isEmpty && requestRow {
                        RequestFieldColumns(key: "Key", keyWidth: keyColumn)
                    } else if !narrow && !fields.isEmpty {
                        HStack(spacing: 4) {
                            Text("Key").frame(width: keyColumn, alignment: .leading)
                            Text("Value")
                        }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            .padding(.leading, 26 + RillControlSize.standard.inset)
                    }
                    ForEach(Array(fields.enumerated()), id: \.element.id) { index, field in
                        let binding = $fields.element(field)
                        let hidden = field.isMasked == true || protected.contains(field.name)
                        // A key can be blank, duplicated or private. Use the same row
                        // number for the editable fields and their immediate actions.
                        let row = "\(noun) \(index + 1)"
                        let values =
                            headers
                            ? InputSuggestions.headerValues(for: field.name, prefix: "") : []
                        layout {
                            HStack(spacing: 4) {
                                Toggle("Enable \(noun)", isOn: binding.enabled)
                                    .toggleStyle(RillCheckboxStyle(iconOnly: true))
                                    .accessibilityLabel("Enable \(row)")
                                SuggestedField(
                                    placeholder: "Key", text: binding.name, items: names,
                                    headers: headers, grouped: requestRow
                                )
                                .focused($editingKey, equals: field.id)
                                .accessibilityLabel("Key for \(row)")
                                .frame(width: narrow ? nil : keyWidth)
                                .rillControlProbe("suggest.key")
                                FieldSuggestions(
                                    title: headers ? "Header names" : "Key suggestions",
                                    icon: "chevron.down", selection: binding.name, items: names,
                                    headerNames: headers
                                )
                                .help(headers ? "Browse headers and their uses" : "Key suggestions")
                                .rillControlProbe("suggest.keys")
                                if noun == "form field" {
                                    TextFileControl(
                                        name: binding.fileTextName, value: binding.value
                                    )
                                    .labelStyle(.iconOnly).fixedSize()
                                }
                            }
                            HStack(spacing: 4) {
                                if requestRow && !narrow {
                                    Divider().frame(height: 18).padding(.trailing, 6)
                                }
                                if hidden {
                                    SecureField("Masked value", text: binding.value)
                                        .accessibilityLabel("Masked value for \(row)")
                                } else {
                                    SuggestedField(
                                        placeholder: "Value or {{variable}}", text: binding.value,
                                        items: values, variables: variables, headers: headers,
                                        grouped: requestRow
                                    )
                                    .accessibilityLabel("Value for \(row)")
                                    .rillControlProbe("suggest.value")
                                    FieldSuggestions(
                                        title: "Value suggestions", icon: "curlybraces",
                                        selection: binding.value, items: values,
                                        variables: variables
                                    )
                                    .help("Value suggestions and environment variables")
                                    MessageToolsButton(
                                        text: binding.value, kind: .text, baseURL: baseURL)
                                }
                                if requestRow {
                                    Button {
                                        binding.wrappedValue.isMasked = hidden ? nil : true
                                    } label: {
                                        Image(systemName: hidden ? "eye" : "eye.slash")
                                    }
                                    .buttonStyle(
                                        RillButtonStyle(emphasis: .quiet, size: .compactIcon)
                                    )
                                    .accessibilityLabel(
                                        hidden ? "Reveal value for \(row)" : "Mask value for \(row)"
                                    )
                                    .help(
                                        hidden
                                            ? "Reveal value"
                                            : "Hide this value in the editor. The value stays in plain text in the workspace."
                                    )
                                }
                                if noun == "variable" {
                                    Button {
                                        if field.name.isEmpty {
                                            binding.wrappedValue.isMasked = hidden ? nil : true
                                        } else {
                                            SharedVariables.mask(
                                                field.name, enabled: !hidden, in: &store.workspace)
                                        }
                                    } label: {
                                        Image(systemName: hidden ? "eye" : "eye.slash")
                                    }
                                    .buttonStyle(
                                        RillButtonStyle(emphasis: .quiet, size: .compactIcon)
                                    )
                                    .help(
                                        hidden
                                            ? "Reveal this variable in all environments"
                                            : "Mask this variable in all environments. Workspace values remain plain text."
                                    )
                                    .accessibilityLabel(
                                        hidden ? "Reveal \(row)" : "Mask \(row)")
                                }
                                Button {
                                    fields.removeAll { $0.id == field.id }
                                } label: {
                                    Image(systemName: requestRow ? "xmark" : "minus.circle")
                                }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                                    .foregroundStyle(.secondary)
                                    .help("Remove \(noun)").accessibilityLabel("Remove \(row)")
                            }.padding(.leading, narrow ? 26 : 0)
                        }
                        .modifier(RequestFieldRow(grouped: requestRow, enabled: field.enabled))
                        .background {
                            if field.id == highlight {
                                RoundedRectangle(cornerRadius: 9).fill(
                                    controlAccent.opacity(0.14)
                                ).padding(-3)
                            }
                        }.id(field.id)
                    }
                    if pathRequest == nil && !requestHeaders {
                        addField.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                    }
                    if fields.isEmpty {
                        let notice = RillNotice(
                            text: requestHeaders
                                ? "Add a header name and value."
                                : "Add a key and value, or use {{variables}} from your environment.",
                            icon: "list.bullet.rectangle"
                        )
                        if requestRow {
                            Button(action: appendField) { notice.contentShape(Rectangle()) }
                                .buttonStyle(RillInlineButtonStyle(radius: 12))
                                .accessibilityHint("Add \(noun)")
                        } else {
                            notice
                        }
                    }
                }.padding(RillSpacing.section)
            }.onChange(of: editingKey) { _, id in
                if let id, requestRow { proxy.scrollTo(id) }
            }.task(id: highlight) {
                if let highlight {
                    await Task.yield()
                    proxy.scrollTo(highlight, anchor: .center)
                }
            }
        }
    }
}
