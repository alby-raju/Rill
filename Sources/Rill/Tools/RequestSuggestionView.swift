import RillCore
import SwiftUI

struct RequestSuggestionView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState private var provider = RequestSuggestion.Provider.custom
    @ViewState private var model = ""
    @ViewState private var address = ""
    @ViewState private var prompt = ""
    @ViewState private var suggestion = ""
    @ViewState private var validated: (text: String, draft: RequestDraft)?
    @ViewState private var problem = ""
    @ViewState private var feedback = ""
    @ViewState private var generating: Task<Void, Never>?
    @ViewState private var saving = false
    @ViewState private var confirm = false
    private static let key = "requestSuggestionProvider"
    private let original: RequestDraft?
    private let onApplied: (@MainActor () -> Void)?
    @ViewState private var confirmReplacement = false

    init(
        prompt: String = "", replacing: RequestDraft? = nil,
        onApplied: (@MainActor () -> Void)? = nil
    ) {
        _prompt = ViewState(wrappedValue: prompt)
        original = replacing
        self.onApplied = onApplied
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RillToolHeading(
                title: "Draft from a description",
                subtitle:
                    "Choose a model you trust. Rill shares your prompt without workspace data. Review and edit the request before saving it as an unsent draft.",
                icon: "text.bubble")
            RillSegments(
                title: "Provider", selection: $provider,
                options: RequestSuggestion.Provider.allCases.map { ($0, $0.rawValue) }
            ).disabled(generating != nil || saving)
            if provider == .device {
                Text(
                    "Requires Apple Intelligence enabled on a compatible Mac running macOS 26 or later."
                ).font(.caption).foregroundStyle(.secondary)
            } else {
                HStack(spacing: RillSpacing.controls) {
                    TextField("Local endpoint, e.g. http://127.0.0.1:8080/suggest", text: $address)
                        .font(.system(.callout, design: .monospaced))
                        .accessibilityLabel("Local provider URL")
                    Button("Remember endpoint") {
                        do {
                            let url = try RequestSuggestion.endpoint(address)
                            RillPreview.preferences.set(url.absoluteString, forKey: Self.key)
                            RillPreview.preferences.set(
                                provider.rawValue, forKey: Self.key + "Kind")
                            RillPreview.preferences.set(model, forKey: Self.key + "Model")
                            feedback = "Provider saved on this Mac."
                        } catch { feedback = error.localizedDescription }
                    }
                    Button("Forget") {
                        RillPreview.preferences.removeObject(forKey: Self.key)
                        RillPreview.preferences.removeObject(forKey: Self.key + "Kind")
                        RillPreview.preferences.removeObject(forKey: Self.key + "Model")
                        model = ""
                        address = ""
                        feedback = ""
                    }
                }.disabled(generating != nil || saving)
                if provider == .ollama {
                    TextField("Installed model name", text: $model).disabled(
                        generating != nil || saving)
                } else {
                    Text(
                        verbatim:
                            #"The provider must accept POST {"prompt":"…"} and return JSON such as {"method":"GET","url":"https://example.test/items"}. Optional fields include name, headers, contentType and body."#
                    )
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            TextField("Describe the request without secrets", text: $prompt, axis: .vertical)
                .lineLimit(2...4).disabled(generating != nil || saving)
            HStack(spacing: RillSpacing.controls) {
                if generating != nil {
                    ProgressView().controlSize(.small)
                    Button("Cancel generation") { cancel() }
                } else {
                    Button(suggestion.isEmpty ? "Generate" : "Regenerate", systemImage: "sparkles")
                    {
                        if suggestion.isEmpty { generate() } else { confirm = true }
                    }.disabled(
                        saving || (provider != .device && address.isEmpty)
                            || (provider == .ollama && model.isEmpty) || prompt.isEmpty)
                }
                Text(feedback).font(.caption).lineLimit(2).foregroundStyle(.secondary)
            }
            Label("Review and edit the request", systemImage: "curlybraces").font(.headline)
            CodeEditor(
                text: $suggestion, contentType: "application/json",
                completions: [], label: "Suggested request JSON"
            )
            .disabled(generating != nil || saving)
            .task(id: suggestion) { await validate() }
            RillToolFooter {
                if let validated, validated.text == suggestion {
                    Label(
                        "\(validated.draft.method.rawValue) · \(URL(string: validated.draft.url)?.host ?? "")",
                        systemImage: "checkmark.circle"
                    ).foregroundStyle(RillPalette.accent).lineLimit(1).truncationMode(.middle)
                } else {
                    Text(problem).font(.caption).foregroundStyle(.orange)
                }
                Spacer()
                Button("Close") { dismiss() }.disabled(saving)
                if original != nil {
                    Button("Update Current Tab…") { confirmReplacement = true }
                        .disabled(
                            !store.canEdit || saving || generating != nil
                                || validated?.text != suggestion)
                }
                Button(
                    original == nil ? "Save as draft" : "Open new draft",
                    systemImage: original == nil ? "checkmark" : "plus"
                ) {
                    save(replacing: false)
                }
                .buttonStyle(RillButtonStyle(emphasis: .primary))
                .disabled(
                    !store.canEdit || saving || generating != nil
                        || validated?.text != suggestion)
            }
        }
        .padding(RillSpacing.sheet).frame(width: 720, height: 600).rillToolControls()
        .onChange(of: provider) { _, choice in
            let remembered =
                RillPreview.preferences.string(forKey: Self.key + "Kind")
                ?? RequestSuggestion.Provider.custom.rawValue
            address =
                remembered == choice.rawValue
                ? (RillPreview.preferences.string(forKey: Self.key) ?? "")
                : choice == .ollama ? "http://127.0.0.1:11434/api/generate" : ""
        }
        .onAppear {
            provider =
                RequestSuggestion.Provider(
                    rawValue: RillPreview.preferences.string(forKey: Self.key + "Kind") ?? "")
                ?? .custom
            address = RillPreview.preferences.string(forKey: Self.key) ?? ""
            model = RillPreview.preferences.string(forKey: Self.key + "Model") ?? ""
        }
        .onDisappear { cancel() }
        .rillConfirmationDialog(
            "Replace this tab’s request?",
            message:
                "This replaces the current draft, including unsaved changes, auth, headers, files, hooks and checks. The request stays in its collection. No request is sent. Any saved version stays unchanged until you save.",
            icon: "arrow.triangle.2.circlepath", isPresented: $confirmReplacement,
            actionTitle: "Replace draft", role: .destructive
        ) { save(replacing: true) }
        .rillConfirmationDialog(
            "Replace your edited suggestion?",
            message: "Your edits will be replaced only if a new suggestion is generated.",
            icon: "sparkles", isPresented: $confirm, actionTitle: "Replace on success",
            role: .destructive
        ) { generate() }
    }

    private func cancel() {
        generating?.cancel()
        generating = nil
    }
    private func generate() {
        let endpoint = address
        let input = prompt
        feedback = ""
        generating = Task {
            defer { if !Task.isCancelled { generating = nil } }
            do {
                let output = try await RequestSuggestion.generate(
                    endpoint: endpoint, prompt: input, provider: provider, model: model)
                try Task.checkCancellation()
                suggestion = output
            } catch {
                if !Task.isCancelled { feedback = error.localizedDescription }
            }
        }
    }
    private func validate() async {
        validated = nil
        problem = ""
        let text = suggestion
        guard !text.isEmpty else { return }
        do {
            try await Task.sleep(for: .milliseconds(180))
            let task = Task.detached { try RequestSuggestion.draft(text) }
            let draft = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            try Task.checkCancellation()
            validated = (text, draft)
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }
    private func save(replacing: Bool) {
        guard store.canEdit, let validated, validated.text == suggestion else { return }
        do {
            if replacing, let original {
                let draft = try RequestSuggestion.replacement(
                    suggestion, original: original, current: store.selected)
                store.update(draft)
                guard store.selected == draft else { throw EditingError.invalidSession }
            } else {
                try store.editor.update(validated.draft, savedIn: store.workspace)
                store.selection = validated.draft.id
            }
            onApplied?()
            saving = true
            Task {
                let durable = await store.checkpoint()
                saving = false
                if durable {
                    dismiss()
                } else {
                    feedback =
                        "Draft opened in memory. Checkpoint failed. Save it from the request tab."
                }
            }
        } catch { feedback = error.localizedDescription }
    }
}
