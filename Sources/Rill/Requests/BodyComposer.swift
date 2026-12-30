import RillCore
import SwiftUI

struct BodyComposer: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var request: RequestDraft
    @ViewState private var editing = false
    @ViewState private var confirmingClear = false
    @ViewState private var fieldDecision: Task<Void, Never>?
    private static let types = [
        ("application/json", "JSON"), ("text/plain", "Text"),
        ("application/xml", "XML"), ("text/yaml", "YAML"),
        ("application/x-www-form-urlencoded", "Raw form"),
    ]
    private var contentLabel: String {
        Self.types.first { $0.0 == request.contentType }?.1
            ?? (request.contentType.isEmpty ? "Unspecified" : request.contentType)
    }
    private var mode: Binding<RequestBodyMode> {
        Binding(
            get: { request.bodyMode ?? .text },
            set: { next in
                guard fieldDecision == nil else { return }
                let snapshot = request
                guard snapshot.hasIndependentForm(for: next) else {
                    selectBody(next, replace: false)
                    return
                }
                fieldDecision = Task {
                    defer { fieldDecision = nil }
                    let choice = await chooseRillAction(
                        "This form already has different fields",
                        detail:
                            "You can switch to the saved alternative or replace its text fields with the current ones. File parts stay with multipart.",
                        icon: "list.bullet.rectangle", first: "Use Saved Fields",
                        second: "Replace Fields")
                    guard !Task.isCancelled, store.canEdit, snapshot == request,
                        store.selection == snapshot.id
                    else { return }
                    switch choice {
                    case .first: selectBody(next, replace: false)
                    case .second: selectBody(next, replace: true)
                    case .cancel: break
                    }
                }
            })
    }
    private func selectBody(_ mode: RequestBodyMode, replace: Bool) {
        var edited = request
        edited.selectBody(mode, replaceAlternative: replace)
        editing = false
        request = edited
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: RillSpacing.controls) {
                Text("Body type").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    .fixedSize()
                RequestChoice(
                    title: "Body type", value: mode.wrappedValue.rawValue, selection: mode,
                    options: RequestBodyMode.allCases.map { ($0, $0.rawValue) }
                ).frame(minWidth: 100, maxWidth: 144)
                if mode.wrappedValue == .text { textOptions } else { Spacer(minLength: 0) }
            }.padding(.horizontal, RillSpacing.section)
            switch request.bodyMode {
            case .none?:
                emptyBody(icon: "nosign", title: "No body") {
                    Text("Only headers and parameters will be sent.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            case .binary?:
                RillScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: "doc.badge.arrow.up")
                                .foregroundStyle(RillPalette.info).accessibilityHidden(true)
                            Text(request.binaryFile?.path ?? "Select a file to send").lineLimit(2)
                                .truncationMode(.middle).textSelection(.enabled)
                            Spacer(minLength: 0)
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
                            }.buttonStyle(RillButtonStyle(size: .compact))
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
                textBody
            }
        }.padding(.vertical, RillSpacing.section)
            .onDisappear { fieldDecision?.cancel() }
    }

    private func emptyBody<Footer: View>(
        icon: String, title: String, edit: (() -> Void)? = nil,
        @ViewBuilder footer: @escaping () -> Footer
    ) -> some View {
        let message = VStack(spacing: RillSpacing.controls) {
            Image(systemName: icon).font(.system(size: 26, weight: .light))
                .accessibilityHidden(true)
            Text(title)
        }
        return GeometryReader { viewport in
            RillScrollView {
                VStack(spacing: RillSpacing.controls) {
                    if let edit {
                        Button(action: edit) { message.contentShape(Rectangle()) }
                            .buttonStyle(.plain).accessibilityLabel("Edit request body")
                            .accessibilityHint(title)
                    } else {
                        message
                    }
                    footer()
                }
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
                .padding(.horizontal, RillSpacing.section)
                .frame(maxWidth: .infinity, minHeight: viewport.size.height)
            }
        }
    }

    private var sendEmpty: some View {
        Button("Send empty text instead") {
            request.bodyMode = .text
            editing = true
        }
        .font(.callout.weight(.medium)).foregroundStyle(.tint)
        .buttonStyle(.plain)
    }
    @ViewBuilder private var textBody: some View {
        if !editing && request.bodyMode == nil && request.body.isEmpty {
            emptyBody(icon: "doc", title: "No payload will be sent.", edit: { editing = true }) {
                sendEmpty
            }
            .contentShape(Rectangle())
            .onTapGesture { editing = true }
            .help("Click to edit the request body")
        } else {
            textEditor
        }
    }

    private var textEditor: some View {
        GeometryReader { viewport in
            RillScrollView {
                VStack(alignment: .leading, spacing: RillSpacing.controls) {
                    CodeEditor(
                        text: $request.body, contentType: request.contentType,
                        completions: InputSuggestions.variables(in: store.environment),
                        baseURL: store.editorLinkBase,
                        requestHeader: .init(title: contentLabel, icon: "curlybraces"),
                        focusOnAppear: editing
                    ).frame(minHeight: 134, maxHeight: .infinity)
                    HStack {
                        if request.body.isEmpty && request.bodyMode == nil {
                            Text("No payload will be sent.")
                            Spacer()
                            sendEmpty
                        } else {
                            Button("Clear body") { confirmingClear = true }
                                .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                            Spacer()
                            Text(
                                request.body.isEmpty
                                    ? "Empty text will be sent."
                                    : "\(request.body.utf8.count) bytes"
                            ).monospacedDigit()
                        }
                    }.font(.callout).foregroundStyle(.secondary)
                }.frame(minHeight: viewport.size.height).padding(.horizontal, RillSpacing.section)
            }
        }
        // Once open, keep the editor and undo stack when deleting the final character.
        .onAppear { editing = true }
        .rillConfirmationDialog(
            "Clear request body?", message: "This removes the raw text from this request.",
            icon: "trash", isPresented: $confirmingClear, actionTitle: "Clear Request Body",
            role: .destructive
        ) {
            var edited = request
            edited.body = ""
            edited.bodyMode = nil
            request = edited
            editing = false
        }
    }

    @ViewBuilder private var textOptions: some View {
        let types = Self.types
        let known = types.contains { $0.0 == request.contentType }
        RequestChoice(
            title: "Content type", value: contentLabel, selection: $request.contentType,
            options: known ? types : types + [(request.contentType, contentLabel)]
        ).frame(minWidth: 82, maxWidth: 114)
        Spacer(minLength: 0)
        if request.contentType == "application/json" {
            Button {
                do { request.body = try JSONTextFormatter.pretty(request.body) } catch {
                    store.error = error.localizedDescription
                }
            } label: {
                ViewThatFits(in: .horizontal) {
                    Label("Format JSON", systemImage: "text.alignleft").fixedSize()
                    Image(systemName: "text.alignleft")
                }
            }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                .help("Format JSON").accessibilityLabel("Format JSON")
                .disabled(request.body.isEmpty)
        }
    }
}

private struct MultipartComposer: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var parts: [MultipartPart]
    private struct Edit: Identifiable {
        let part: MultipartPart
        let creating: Bool
        var id: UUID { part.id }
    }
    @ViewState private var editing: Edit?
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
                        Button("Edit…") {
                            editing = Edit(part: binding.wrappedValue, creating: false)
                        }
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
                    editing = Edit(part: part, creating: true)
                }.buttonStyle(RillButtonStyle(size: .compact))
                Text(
                    "The generated boundary and content type always match the body. Exports include file paths and metadata, not attached files. Total upload limit: 256 MiB."
                ).font(.caption).foregroundStyle(.secondary)
            }
        }.sheet(item: $editing) { edit in
            MultipartPartEditor(original: edit.part, creating: edit.creating) { updated in
                defer { editing = nil }
                guard store.canEdit, editing?.id == edit.id else { return }
                if edit.creating {
                    parts.append(updated)
                } else if let index = parts.firstIndex(of: edit.part) {
                    parts[index] = updated
                }
            }
        }.onChange(of: store.selection) { _, _ in editing = nil }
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
    let creating: Bool
    let apply: (MultipartPart) -> Void
    init(original: MultipartPart, creating: Bool, apply: @escaping (MultipartPart) -> Void) {
        _draft = ViewState(wrappedValue: original)
        self.creating = creating
        self.apply = apply
    }
    @ViewState<String?> private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            RillToolHeading(
                title: creating ? "Add a multipart field" : "Edit multipart field",
                subtitle: "Request body", icon: "list.bullet.rectangle", guide: .multipart)
            HStack {
                TextField("Name", text: $draft.name)
                RillSegments(
                    title: "Kind", selection: $draft.kind,
                    options: MultipartPartKind.allCases.map { ($0, $0.rawValue) }
                )
                .frame(maxWidth: 260)
            }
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
                Spacer(minLength: 0)
            } else {
                if draft.kind == .text {
                    TextFileControl(name: $draft.fileTextName, value: $draft.value)
                }
                CodeEditor(
                    text: $draft.value,
                    contentType: draft.kind == .json ? "application/json" : draft.contentType,
                    completions: [], baseURL: store.editorLinkBase
                )
                .frame(minHeight: 76)
            }
            if draft.kind != .json { TextField("Content type", text: $draft.contentType) }
            if let error { Text(error).foregroundStyle(.red) }
            RillToolFooter {
                Spacer()
                Button(creating ? "Add Field" : "Apply Changes") { apply(draft) }.buttonStyle(
                    RillButtonStyle(emphasis: .primary)
                )
                .keyboardShortcut(.defaultAction)
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.rillDialogFrame(.form)
    }
}
