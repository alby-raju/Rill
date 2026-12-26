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
            HStack {
                Text("Payload").font(.system(size: 13, weight: .semibold))
                Spacer()
                RillSelect(title: "Body type", value: mode.wrappedValue.rawValue, selection: mode) {
                    ForEach(RequestBodyMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.frame(width: RillControlWidth.selector)
            }
            switch request.bodyMode {
            case .none?:
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "doc").font(.system(size: 24)).foregroundStyle(
                        RillPalette.accent)
                    VStack(alignment: .leading, spacing: 7) {
                        Text("No payload needed").font(.system(size: 14, weight: .semibold))
                        Text(
                            "Headers and parameters are still sent. Choose a payload type above to add a body."
                        ).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(
                            horizontal: false, vertical: true)
                    }
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RillPalette.accent.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
                Spacer(minLength: 0)
            case .binary?:
                HStack {
                    Button("Select file…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = false
                        if panel.runModal() == .OK, let url = panel.url {
                            do { request.binaryFile = try UploadFileReference.capture(url) } catch {
                                store.error = error.localizedDescription
                            }
                        }
                    }
                    Text(request.binaryFile?.path ?? "No file selected").lineLimit(2).textSelection(
                        .enabled)
                }
                TextField(
                    "Content type",
                    text: Binding(
                        get: { request.binaryContentType ?? request.contentType },
                        set: { request.binaryContentType = $0 }))
                Text(
                    "Files are streamed through a private temporary snapshot, up to 256 MiB. Changed files must be selected again. Exports retain paths and metadata, not file contents."
                ).font(.caption).foregroundStyle(.secondary)
            case .multipart?:
                MultipartComposer(
                    parts: Binding(
                        get: { request.multipartParts ?? [] }, set: { request.editMultipart($0) })
                )
            case .form?:
                if request.multipartParts?.contains(where: { $0.kind == .file }) == true {
                    Text("File parts are retained. Switch to multipart to send them.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                FieldEditor(
                    fields: Binding(
                        get: { request.formFields ?? [] }, set: { request.editForm($0) }),
                    noun: "form field")
            default:
                HStack {
                    RillSelect(
                        title: "Content type",
                        value: request.contentType == "application/json"
                            ? "JSON"
                            : request.contentType == "text/yaml"
                                ? "YAML"
                                : request.contentType == "application/xml"
                                    ? "XML"
                                    : request.contentType == "text/plain" ? "Text" : "Raw form",
                        selection: $request.contentType
                    ) {
                        Text("JSON").tag("application/json")
                        Text("Text").tag("text/plain")
                        Text("XML").tag("application/xml")
                        Text("YAML").tag("text/yaml")
                        Text("Raw form").tag("application/x-www-form-urlencoded")
                    }.frame(width: 155)
                    Spacer()
                    Button("Format JSON") {
                        do { request.body = try JSONTextFormatter.pretty(request.body) } catch {
                            store.error = error.localizedDescription
                        }
                    }.disabled(request.contentType != "application/json")
                }
                CodeEditor(
                    text: $request.body, contentType: request.contentType,
                    completions: InputSuggestions.variables(in: store.environment),
                    baseURL: store.editorLinkBase
                ).id(request.id)
                if request.bodyMode == nil && request.body.isEmpty {
                    HStack {
                        Text("No payload will be sent.").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Send empty text instead") { request.bodyMode = .text }.buttonStyle(
                            RillButtonStyle(emphasis: .quiet))
                    }
                }
            }
        }.padding(18).textFieldStyle(RillTextFieldStyle()).buttonStyle(RillButtonStyle())
    }
}

private struct MultipartComposer: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var parts: [MultipartPart]
    @ViewState<MultipartPart?> private var editing: MultipartPart?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach($parts) { binding in
                    let partID = binding.wrappedValue.id
                    HStack {
                        Toggle("Enabled", isOn: binding.enabled).labelsHidden()
                        TextField("Name", text: binding.name)
                        Text(binding.wrappedValue.kind.rawValue).foregroundStyle(.secondary)
                        Button("Edit…") { editing = binding.wrappedValue }
                        Button {
                            move(partID, by: -1)
                        } label: {
                            Image(systemName: "arrow.up")
                        }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .icon))
                            .help("Move part earlier").accessibilityLabel("Move part earlier")
                        Button {
                            move(partID, by: 1)
                        } label: {
                            Image(systemName: "arrow.down")
                        }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .icon))
                            .help("Move part later").accessibilityLabel("Move part later")
                        Button {
                            parts.removeAll { $0.id == partID }
                        } label: {
                            Image(systemName: "minus.circle")
                        }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .icon))
                            .help("Remove part").accessibilityLabel("Remove part")
                    }
                }
                Button("Add part", systemImage: "plus") {
                    var part = MultipartPart()
                    part.name = "field"
                    parts.append(part)
                    editing = part
                }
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
            Text("Edit multipart part").font(.title2)
            TextField("Name", text: $draft.name)
            Picker("Kind", selection: $draft.kind) {
                ForEach(MultipartPartKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if draft.kind == .file {
                Button("Select file…") {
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
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") { apply(draft) }.keyboardShortcut(.defaultAction)
            }
        }.padding(RillSpacing.sheet).frame(width: 650, height: 450).rillToolControls()
    }
}
