import RillCore
import RillProviders
import SwiftUI

struct RequestSuggestionView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState private var provider = RequestSuggestion.Provider.device
    @ViewState private var address = ""
    @ViewState private var prompt = ""
    @ViewState private var suggestion = ""
    @ViewState private var usage: DeviceTokenUsage?
    @ViewState private var validated: (text: String, draft: RequestDraft)?
    @ViewState private var problem = ""
    @ViewState private var feedback = ""
    @ViewState private var generating: Task<Void, Never>?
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
                    "Rill shares only your prompt with the selected model. Review and edit the suggested request before applying it. Nothing is sent to the API.",
                icon: "text.bubble", guide: .draft)
            RillScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    RillSegments(
                        title: "Provider", selection: $provider,
                        options: [RequestSuggestion.Provider.device, .custom].map {
                            ($0, $0.rawValue)
                        }
                    ).disabled(generating != nil)
                    if provider == .device {
                        HStack {
                            Text(
                                AgentSettings.deviceIssue
                                    ?? "Apple Intelligence runs on this Mac at no charge.")
                            Spacer()
                            if let usage { DeviceTokenMeter(usage: usage) }
                        }.font(.caption).foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: RillSpacing.controls) {
                            TextField(
                                "Local endpoint, e.g. http://127.0.0.1:8080/suggest", text: $address
                            )
                            .font(.system(.callout, design: .monospaced))
                            .accessibilityLabel("Local provider URL")
                            Button("Remember endpoint") {
                                do {
                                    let url = try RequestSuggestion.endpoint(address)
                                    RillPreview.preferences.set(
                                        url.absoluteString, forKey: Self.key)
                                    RillPreview.preferences.set(
                                        provider.rawValue, forKey: Self.key + "Kind")
                                    feedback = "Provider saved on this Mac."
                                } catch { feedback = error.localizedDescription }
                            }
                            Button("Forget") {
                                RillPreview.preferences.removeObject(forKey: Self.key)
                                RillPreview.preferences.removeObject(forKey: Self.key + "Kind")
                                RillPreview.preferences.removeObject(forKey: Self.key + "Model")
                                address = ""
                                feedback = ""
                            }
                        }.disabled(generating != nil)
                        Text(
                            verbatim:
                                #"The provider must accept POST {"prompt":"…"} and return JSON such as {"method":"GET","url":"https://example.test/items"}. Optional fields include name, headers, contentType and body."#
                        )
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    TextField(
                        "Describe the request without secrets", text: $prompt, axis: .vertical
                    )
                    .lineLimit(2...4).disabled(generating != nil)
                    HStack(spacing: RillSpacing.controls) {
                        if generating != nil {
                            ThinkingWave()
                            Text("Generating request…").font(.callout.weight(.medium))
                            Button("Cancel generation") { cancel() }
                        } else {
                            Button(
                                suggestion.isEmpty ? "Generate" : "Regenerate",
                                systemImage: "sparkles"
                            ) {
                                if suggestion.isEmpty { generate() } else { confirm = true }
                            }.disabled(
                                prompt.isEmpty
                                    || (provider == .custom
                                        ? address.isEmpty : AgentSettings.deviceIssue != nil)
                            )
                        }
                        Text(feedback).font(.caption).lineLimit(2).foregroundStyle(.secondary)
                    }
                }.padding(3)
            }.frame(maxHeight: provider == .device ? 165 : 220)
            Label("Review and edit the request", systemImage: "curlybraces").font(.headline)
            CodeEditor(
                text: $suggestion, contentType: "application/json",
                completions: [], label: "Suggested request JSON"
            )
            .disabled(generating != nil)
            .task(id: suggestion) { await validate() }
            RillToolFooter {
                if let validated, validated.text == suggestion {
                    let method = validated.draft.method
                    let verb = Text(verbatim: method.rawValue).foregroundStyle(methodColor(method))
                    Label {
                        Text("\(verb) · \(URL(string: validated.draft.url)?.host ?? "")")
                    } icon: {
                        Image(systemName: "checkmark.circle")
                    }
                    .foregroundStyle(RillPalette.accent).lineLimit(1).truncationMode(.middle)
                } else {
                    Text(problem).font(.caption).foregroundStyle(.orange)
                }
                Spacer()
                if original != nil {
                    Button("Update Current Tab") { confirmReplacement = true }
                        .disabled(
                            !store.canEdit || generating != nil
                                || validated?.text != suggestion)
                }
                Button(
                    original == nil ? "Create request" : "Open as new request",
                    systemImage: original == nil ? "checkmark" : "plus"
                ) {
                    apply(replacing: false)
                }
                .buttonStyle(RillButtonStyle(emphasis: .primary))
                .disabled(
                    !store.canEdit || generating != nil
                        || validated?.text != suggestion)
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .rillDialogFrame(.review, scrolling: true)
        .onAppear {
            let defaults = RillPreview.preferences
            let kind = defaults.string(forKey: Self.key + "Kind")
            // Never send a prompt to a retired provider's URL as a custom endpoint.
            guard kind == nil || kind == RequestSuggestion.Provider.custom.rawValue else { return }
            guard let endpoint = defaults.string(forKey: Self.key),
                (try? RequestSuggestion.endpoint(endpoint)) != nil
            else { return }
            address = endpoint
            provider = .custom
        }
        .onChange(of: provider) { _, _ in feedback = "" }
        .onDisappear { cancel() }
        .rillConfirmationDialog(
            "Replace this tab’s request?",
            message:
                "This replaces the current request, including auth, headers, files, hooks and checks. The request stays in its collection. Rill saves the replacement automatically. Nothing is sent to the API.",
            icon: "arrow.triangle.2.circlepath", isPresented: $confirmReplacement,
            actionTitle: "Replace request", role: .destructive
        ) { apply(replacing: true) }
        .rillConfirmationDialog(
            "Replace your edited suggestion?",
            message: "Your edits will be replaced only if a new suggestion is generated.",
            icon: "sparkles", isPresented: $confirm, actionTitle: "Replace on success",
            role: .destructive
        ) { generate() }
    }

    private func cancel() {
        generating?.cancel()
        if usage?.complete == false { usage = nil }
        generating = nil
    }
    private func generate() {
        let endpoint = address
        let input = prompt
        feedback = ""
        usage = nil
        generating = Task {
            defer { if !Task.isCancelled { generating = nil } }
            do {
                let output = try await RequestSuggestion.generate(
                    endpoint: endpoint, prompt: input, provider: provider
                ) { counts in
                    if !Task.isCancelled { usage = counts }
                }
                try Task.checkCancellation()
                suggestion = output
            } catch {
                if !Task.isCancelled {
                    usage = nil
                    feedback = error.localizedDescription
                }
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
    private func apply(replacing: Bool) {
        guard store.canEdit, let validated, validated.text == suggestion else { return }
        do {
            if replacing, let original {
                let draft = try RequestSuggestion.replacement(
                    suggestion, original: original, current: store.selected)
                store.update(draft)
                guard store.selected == draft else { throw EditingError.invalidSession }
            } else {
                try store.addRequest(validated.draft)
            }
            onApplied?()
            dismiss()
        } catch { feedback = error.localizedDescription }
    }
}
