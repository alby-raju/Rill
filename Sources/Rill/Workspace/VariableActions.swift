import RillCore
import SwiftUI

struct VariableActions: View {
    @EnvironmentObject private var store: WorkbenchStore
    let name: String
    let back: () -> Void
    let done: () -> Void

    private struct Context: Equatable, Sendable {
        var workspace: Workspace
        var editor: EditorSessionState
        var name: String
        var replacement: String
    }
    @ViewState private var replacement = ""
    @ViewState private var pending: VariableRefactoring? = nil
    @ViewState private var captured: Context? = nil
    @ViewState private var locations = [String]()
    @ViewState private var occurrence = 0
    @ViewState private var draft: RequestDraft? = nil
    @ViewState private var problem = ""
    @ViewState private var busy = false

    var body: some View {
        let context = Context(
            workspace: store.workspace, editor: store.editor,
            name: name, replacement: replacement)
        HStack {
            Button("Back", systemImage: "chevron.left", action: back)
                .labelStyle(.iconOnly).buttonStyle(
                    RillButtonStyle(emphasis: .quiet, size: .compactIcon)
                )
                .help("Back")
            Text("{{\(name)}}").font(.headline).lineLimit(1)
            Spacer()
            CopyButton("Copy reference") {
                MessageClipboard.copy("{{" + name + "}}")
            }
        }
        Text("Rename across workspace").font(.headline)
        TextField("New name", text: $replacement)
        Text(
            "Updates variable definitions and references in environments, requests and profiles. History and foreign scripts stay unchanged."
        )
        .font(.caption).foregroundStyle(.secondary)
        if let pending, context == captured {
            Text("\(pending.definitions) definitions · \(pending.references) references")
            Button("Apply Rename", systemImage: "checkmark") {
                guard store.canEdit, captured?.workspace == store.workspace,
                    captured?.editor == store.editor
                else { return }
                store.workspace = pending.workspace
                store.editor = pending.editor
                done()
            }.buttonStyle(RillButtonStyle(emphasis: .primary, size: .compact))
                .disabled(!store.canEdit)
                .frame(maxWidth: .infinity, alignment: .trailing)
        } else if busy {
            ProgressView().controlSize(.small)
        }
        Divider()
        Text("Edit one reference in this request").font(.headline)
        if draft == store.selected && !locations.isEmpty {
            RillSelect(
                title: "Reference",
                value: locations.indices.contains(occurrence)
                    ? "\(occurrence + 1). \(locations[occurrence])" : "Select a reference",
                selection: $occurrence, size: .compact,
                options: locations.indices.map { ($0, "\($0 + 1). \(locations[$0])") }
            )
            Text(
                "Inline saves the active environment value in the request as plain text. Escape sends the reference literally."
            )
            .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: RillSpacing.controls) {
                Spacer()
                Button("Inline value") { edit(escape: false) }
                Button("Escape reference") { edit(escape: true) }
            }.disabled(!store.canEdit)
        } else {
            Text("No matching reference in this request.").foregroundStyle(.secondary)
        }
        if !problem.isEmpty { Text(problem).font(.caption).foregroundStyle(.orange) }
        Color.clear.frame(height: 1)
            .task(id: store.selected) {
                locations = []
                occurrence = 0
                guard let selected = store.selected else { return }
                let key = name
                let task = Task.detached { try VariableRefactoring.locations(key, in: selected) }
                do {
                    let labels = try await withTaskCancellationHandler {
                        try await task.value
                    } onCancel: {
                        task.cancel()
                    }
                    try Task.checkCancellation()
                    locations = labels
                    draft = selected
                } catch { if !Task.isCancelled { problem = error.localizedDescription } }
            }
            .task(id: context) {
                pending = nil
                problem = ""
                busy = false
                guard !context.replacement.isEmpty else { return }
                busy = true
                do {
                    try await Task.sleep(for: .milliseconds(260))
                    let worker = Task.detached {
                        try VariableRefactoring.rename(
                            context.name, to: context.replacement,
                            in: context.workspace, editor: context.editor)
                    }
                    let result = try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: {
                        worker.cancel()
                    }
                    try Task.checkCancellation()
                    captured = context
                    pending = result
                } catch { if !Task.isCancelled { problem = error.localizedDescription } }
                if !Task.isCancelled { busy = false }
            }
    }

    private func edit(escape: Bool) {
        guard store.canEdit, let draft, draft == store.selected else { return }
        do {
            let updated = try VariableRefactoring.replace(
                name, occurrence: occurrence, in: draft,
                environment: store.environment, escape: escape)
            store.update(updated)
            done()
        } catch { problem = error.localizedDescription }
    }
}
