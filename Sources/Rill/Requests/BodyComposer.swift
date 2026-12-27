import RillCore
import SwiftUI

struct BodyComposer: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var request: RequestDraft
    private var mode: Binding<RequestBodyMode> {
        Binding(
            get: { request.bodyMode ?? .text },
            set: { next in
                var edited = request
                var replace = false
                if edited.hasIndependentForm(for: next) {
                    let alert = NSAlert()
                    alert.messageText = "This form already has different fields"
                    alert.informativeText =
                        "You can switch to the saved alternative or replace its text fields with the current ones. File parts stay with multipart."
                    alert.addButton(withTitle: "Use Saved Fields")
                    alert.addButton(withTitle: "Replace Fields")
                    alert.addButton(withTitle: "Cancel")
                    switch alert.runModal() {
                    case .alertFirstButtonReturn: break
                    case .alertSecondButtonReturn: replace = true
                    default: return
                    }
                }
                edited.selectBody(next, replaceAlternative: replace)
                request = edited
            })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: RillSpacing.controls) {
                Text("Body type").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    .fixedSize()
                RillSelect(
                    title: "Body type", value: mode.wrappedValue.rawValue, selection: mode,
                    size: .compact, options: RequestBodyMode.allCases.map { ($0, $0.rawValue) }
                ).frame(minWidth: 106, maxWidth: RillControlWidth.selector)
                if mode.wrappedValue == .text { textOptions } else { Spacer(minLength: 0) }
            }.padding(.horizontal, RillSpacing.section)
            switch request.bodyMode {
            case .none?:
                RillScrollView {
                    RillNotice(
                        text:
                            "Only headers and parameters will be sent. Choose a payload type to add a body.",
                        icon: "doc"
                    ).padding(.horizontal, RillSpacing.section)
                }
            case .binary?:
                RillScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Button("Select file…", systemImage: "paperclip") {
                                let panel = NSOpenPanel()
                                panel.canChooseDirectories = false
                                if panel.runModal() == .OK, let url = panel.url {
                                    do {
                                        request.binaryFile = try UploadFileReference.capture(url)
                                    } catch {
                                        store.error = error.localizedDescription
                                    }
                                }
                            }
                            Text(request.binaryFile?.path ?? "No file selected").lineLimit(2)
                                .truncationMode(.middle).textSelection(.enabled)
                        }
                        TextField(
                            "Content type",
                            text: Binding(
                                get: { request.binaryContentType ?? request.contentType },
                                set: { request.binaryContentType = $0 }))
                        RillNotice(
                            text:
                                "Files stream through a private snapshot up to 256 MiB. Select changed files again. Exports retain paths and metadata only.",
                            icon: "lock.doc")
                    }.padding(.horizontal, RillSpacing.section)
                }
            case .multipart?:
                MultipartComposer(
                    parts: Binding(
                        get: { request.multipartParts ?? [] }, set: { request.editMultipart($0) })
                ).padding(.horizontal, RillSpacing.section)
            case .form?:
                if request.multipartParts?.contains(where: { $0.kind == .file }) == true {
                    Text("File parts are retained. Switch to multipart to send them.")
                        .font(.caption).foregroundStyle(.secondary).padding(
                            .horizontal, RillSpacing.section)
                }
                FieldEditor(
                    fields: Binding(
                        get: { request.formFields ?? [] }, set: { request.editForm($0) }),
                    noun: "form field")
            default:
                GeometryReader { viewport in
                    RillScrollView {
                        VStack(alignment: .leading, spacing: RillSpacing.controls) {
                            CodeEditor(
                                text: $request.body, contentType: request.contentType,
                                completions: InputSuggestions.variables(in: store.environment),
                                baseURL: store.editorLinkBase
                            ).id(request.id).frame(minHeight: 155, maxHeight: .infinity)
                            if request.bodyMode == nil && request.body.isEmpty {
                                HStack {
                                    Text("No payload will be sent.").font(.caption).foregroundStyle(
                                        .secondary)
                                    Spacer()
                                    Button("Send empty text instead") { request.bodyMode = .text }
                                        .buttonStyle(
                                            RillButtonStyle(emphasis: .quiet, size: .compact))
                                }
                            }
                        }.frame(minHeight: viewport.size.height).padding(
                            .horizontal, RillSpacing.section)
                    }
                }
            }
        }.padding(.vertical, RillSpacing.section)
    }

    private var textOptions: some View {
        let types = [
            ("application/json", "JSON"), ("text/plain", "Text"),
            ("application/xml", "XML"), ("text/yaml", "YAML"),
            ("application/x-www-form-urlencoded", "Raw form"),
        ]
        let known = types.first { $0.0 == request.contentType }
        let current =
            known ?? (
                request.contentType,
                request.contentType.isEmpty ? "Unspecified" : request.contentType
            )
        return HStack(spacing: RillSpacing.controls) {
            RillSelect(
                title: "Content type", value: current.1,
                selection: $request.contentType, size: .compact,
                options: known == nil ? types + [current] : types
            ).frame(minWidth: 86, maxWidth: 125)
            Spacer(minLength: 0)
            Button {
                do { request.body = try JSONTextFormatter.pretty(request.body) } catch {
                    store.error = error.localizedDescription
                }
            } label: {
                ViewThatFits(in: .horizontal) {
                    Label("Format JSON", systemImage: "text.alignleft").fixedSize()
                    Image(systemName: "text.alignleft")
                }
            }.buttonStyle(RillButtonStyle(size: .compact))
                .help("Format JSON").accessibilityLabel("Format JSON")
                .disabled(request.contentType != "application/json")
        }
    }
}

private struct MultipartComposer: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var parts: [MultipartPart]
    @ViewState<MultipartPart?> private var editing: MultipartPart?
    var body: some View {
        RillScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach($parts) { binding in
                    let partID = binding.wrappedValue.id
                    HStack(spacing: 6) {
                        Toggle("Enable part", isOn: binding.enabled)
                            .toggleStyle(RillCheckboxStyle(iconOnly: true))
                        TextField("Name", text: binding.name)
                        Text(binding.wrappedValue.kind.rawValue).font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Button("Edit…") { editing = binding.wrappedValue }
                        Button {
                            move(partID, by: -1)
                        } label: {
                            Image(systemName: "arrow.up")
                        }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                            .disabled(parts.first?.id == partID)
                            .help("Move part earlier").accessibilityLabel("Move part earlier")
                        Button {
                            move(partID, by: 1)
                        } label: {
                            Image(systemName: "arrow.down")
                        }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                            .disabled(parts.last?.id == partID)
                            .help("Move part later").accessibilityLabel("Move part later")
                        Button {
                            parts.removeAll { $0.id == partID }
                        } label: {
                            Image(systemName: "minus.circle")
                        }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                            .help("Remove part").accessibilityLabel("Remove part")
                    }.rillControls(size: .compact)
                }
                Button("Add part", systemImage: "plus") {
                    var part = MultipartPart()
                    part.name = "field"
                    parts.append(part)
                    editing = part
                }.buttonStyle(RillButtonStyle(size: .compact))
                Text(
                    "The generated boundary and content type always match the body. Exports include file paths and metadata, not attached files. Total upload limit: 256 MiB."
                ).font(.caption).foregroundStyle(.secondary)
            }
        }.sheet(item: $editing) { part in
            MultipartPartEditor(original: part) { updated in
                if let index = parts.firstIndex(where: { $0.id == updated.id }) {
                    parts[index] = updated
                }
                editing = nil
            }
        }
    }
    private func move(_ id: UUID, by offset: Int) {
        guard let index = parts.firstIndex(where: { $0.id == id }),
            parts.indices.contains(index + offset)
        else { return }
        parts.swapAt(index, index + offset)
    }
}
private struct MultipartPartEditor: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState<MultipartPart> private var draft: MultipartPart
    let apply: (MultipartPart) -> Void
    init(original: MultipartPart, apply: @escaping (MultipartPart) -> Void) {
        _draft = ViewState(wrappedValue: original)
        self.apply = apply
    }
    @ViewState<String?> private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Edit multipart part").font(.title2.weight(.semibold))
                Spacer()
                RillSegments(
                    title: "Kind", selection: $draft.kind,
                    options: MultipartPartKind.allCases.map { ($0, $0.rawValue) }
                )
                .frame(maxWidth: 260)
            }
            TextField("Name", text: $draft.name)
            if draft.kind == .file {
                Button("Select file…", systemImage: "paperclip") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = false
                    if panel.runModal() == .OK, let url = panel.url {
                        do {
                            draft.file = try UploadFileReference.capture(url)
                            draft.filename = url.lastPathComponent
                            draft.contentType = "application/octet-stream"
                        } catch { self.error = error.localizedDescription }
                    }
                }
                Text(draft.file?.path ?? "No file selected").textSelection(.enabled)
                TextField("Filename", text: $draft.filename)
            } else {
                if draft.kind == .text {
                    TextFileControl(name: $draft.fileTextName, value: $draft.value)
                }
                CodeEditor(
                    text: $draft.value,
                    contentType: draft.kind == .json ? "application/json" : draft.contentType,
                    completions: [], baseURL: store.editorLinkBase)
            }
            if draft.kind != .json { TextField("Content type", text: $draft.contentType) }
            if let error { Text(error).foregroundStyle(.red) }
            RillToolFooter {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply", systemImage: "checkmark") { apply(draft) }.buttonStyle(
                    RillButtonStyle(emphasis: .primary)
                )
                .keyboardShortcut(.defaultAction)
            }
        }.padding(RillSpacing.sheet).frame(width: 650, height: 450).rillToolControls()
    }
}
