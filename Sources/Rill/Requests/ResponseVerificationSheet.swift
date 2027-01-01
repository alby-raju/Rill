import RillCore
import SwiftUI

struct VerifyResponseButton: View {
    @Binding var request: RequestDraft
    @ViewState private var showing = false
    var body: some View {
        Button("Verify a check", systemImage: "checkmark.seal") { showing = true }
            .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
            .help("Test a rule against passing and failing examples before editing the draft")
            .sheet(isPresented: $showing) { ResponseVerificationSheet(request: $request) }
    }
}

private struct ResponseVerificationSheet: View {
    @PayloadTextSize private var payloadSize
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @Binding var request: RequestDraft
    @ViewState private var positive = Example()
    @ViewState private var negative = Example()
    @ViewState private var useCurrent = false
    @ViewState private var kind = AssertionKind.jsonEquals
    @ViewState private var selector = ""
    @ViewState private var expected = ""
    @ViewState private var review: VerifiedResponseCheck?
    @ViewState private var issue: String?
    @ViewState private var checking = false
    @ViewState private var work: Task<Void, Never>?

    private struct Example: Sendable, Equatable {
        var status = "200"
        var body = ""
        var headers = ""

        func make(for request: RequestDraft) throws -> Exchange {
            guard let status = Int(status), body.utf8.count + headers.utf8.count <= 64 * 1024 else {
                throw ResponseVerificationError.incomplete
            }
            let fields = try headers.split(whereSeparator: \.isNewline).map { line -> Field in
                let parts = line.split(
                    separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                guard parts.count == 2, HTTPEncoding.isHeaderName(String(parts[0])) else {
                    throw ResponseVerificationError.invalidRule
                }
                return Field(
                    name: String(parts[0]), value: parts[1].trimmingCharacters(in: .whitespaces))
            }
            return ResponseRuleSuggestions.example(
                for: request, status: status, body: body, headers: fields)
        }
    }

    private var current: Exchange? {
        guard let response = store.response, response.requestID == request.id else { return nil }
        return response
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            HStack {
                RillToolHeading(
                    title: "Verify a response check",
                    subtitle:
                        "Compare local examples for \(RunConsole.label(request.name)). No requests are sent.",
                    icon: "checkmark.seal", guide: .checks)
                Spacer()
                PayloadZoom()
            }.padding(.trailing, 34)
            RillScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    inputs.disabled(checking || review != nil)
                    if let review {
                        results(review)
                    } else if let issue {
                        Label(issue, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(RillPalette.destructive).fixedSize(
                                horizontal: false, vertical: true)
                    }
                }
                .padding(4)
            }
            RillToolFooter {
                Spacer()
                if checking {
                    ProgressView().controlSize(.small).accessibilityLabel("Checking examples")
                } else if let review {
                    Button("Edit examples") { reset() }
                    Button("Apply to draft") {
                        do {
                            try apply(review)
                            dismiss()
                        } catch { reset(error.localizedDescription) }
                    }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .disabled(!store.canEdit || store.running)
                } else {
                    Button("Compare examples", action: compare)
                        .buttonStyle(RillButtonStyle(emphasis: .primary))
                }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .rillDialogFrame(.review)
        .onReceive(store.$editor.dropFirst()) { _ in invalidate() }
        .onReceive(store.$workspace.dropFirst()) { _ in invalidate() }
        .onChange(of: store.secretRevision) { invalidate() }
        .onChange(of: current?.id) {
            useCurrent = false
            invalidate()
        }
        .onDisappear { work?.cancel() }
    }

    private var inputs: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                RequestChoice(
                    title: "Assertion kind", value: kind.optionTitle, selection: $kind,
                    size: .compact,
                    options: AssertionKind.allCases.map { ($0, $0.optionTitle) }
                ).frame(width: 180)
                    .onChange(of: kind) {
                        selector = ""
                        expected = ""
                    }
                if kind == .jsonEquals || kind == .headerContains || kind == .headerExists {
                    TextField(
                        kind == .jsonEquals ? "JSON path, e.g. $.ok" : "Header name",
                        text: $selector)
                }
                if kind != .headerExists {
                    TextField(
                        kind == .jsonEquals ? "Expected JSON, e.g. true" : "Expected value",
                        text: $expected)
                }
            }.textFieldStyle(RillTextFieldStyle())
            if kind == .jsonEquals {
                Text(
                    "JSON equality needs a value in both examples. To require only presence, use a linked contract that requires the field."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
            if current != nil {
                Toggle(
                    "Use this request’s latest response as the passing example", isOn: $useCurrent
                ).rillExplain("Use this request’s latest response as the passing example")
                    .toggleStyle(RillSwitchStyle()).controlSize(.small)
                    .onChange(of: useCurrent) {
                        if useCurrent, selector.isEmpty, expected.isEmpty,
                            let rule = ResponseRuleSuggestions(response: current).assertion,
                            rule.kind == kind
                        {
                            selector = rule.selector
                            expected = rule.expected
                        }
                    }
            }
            HStack(alignment: .top, spacing: 14) {
                if useCurrent, let current {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Passing example").font(.headline)
                        Text("Latest response · HTTP \(current.status)")
                        Text("\(current.body.count) bytes · \(current.headers.count) headers")
                            .foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    example("Passing example", $positive)
                }
                example("Failing example", $negative)
            }
            Text(
                "Examples stay local and are discarded when this sheet closes. A check stores its selector and expected value as plain text. Keep secrets out of the rule."
            )
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func example(_ title: String, _ value: Binding<Example>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            HStack {
                Text("HTTP status")
                TextField("200", text: value.status).accessibilityLabel(title + " status")
                    .frame(width: 90).textFieldStyle(RillTextFieldStyle())
            }
            Text("Headers · one Name: Value per line").font(.caption)
            textInput(value.headers, label: title + " headers", height: 40)
            Text("Body").font(.caption)
            textInput(value.body, label: title + " body", height: 84)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func textInput(_ value: Binding<String>, label: String, height: CGFloat) -> some View {
        TextEditor(text: value).font(.system(size: payloadSize, design: .monospaced))
            .autocorrectionDisabled()
            .scrollContentBackground(.hidden).padding(6).rillToolPanel().frame(
                height: max(height, ceil(payloadSize * 1.3) + 16)
            )
            .accessibilityLabel(label)
    }

    private func results(_ review: VerifiedResponseCheck) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(
                "Accepted the passing example and rejected the failing example",
                systemImage: "checkmark.circle"
            )
            .font(.headline).foregroundStyle(RillPalette.accent)
            if let status = review.addedStatus {
                Text(
                    "Add expected HTTP \(status). This narrows the default file-run check from any 2xx to this status."
                )
            }
            Text(
                "Add one \(review.rule.kind.optionTitle.lowercased()) assertion as shown above. Keep all existing checks."
            )
            if review.validatedCaptures > 0 {
                Text(
                    "\(review.validatedCaptures) captures resolved on the passing example. No values stored."
                )
            }
            Text("These local examples do not establish a server or CI result.").font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func invalidate() {
        guard checking || review != nil else { return }
        reset(ResponseVerificationError.stale.localizedDescription)
    }

    private func reset(_ message: String? = nil) {
        work?.cancel()
        work = nil
        checking = false
        review = nil
        issue = message
    }

    private func apply(_ verified: VerifiedResponseCheck) throws {
        guard store.canEdit, !store.running, store.selection == request.id,
            review?.rule.id == verified.rule.id
        else { throw ResponseVerificationError.stale }
        let updated = try verified.applying(to: request)
        reset()
        request = updated
    }

    private func compare() {
        reset()
        var rule = ResponseAssertion()
        rule.kind = kind
        rule.selector = selector
        rule.expected = expected
        let draft = request
        let latest = useCurrent ? current : nil
        guard !useCurrent || latest != nil else { return }
        checking = true
        work = Task { [positive, negative, rule] in
            let worker = Task.detached(priority: .userInitiated) {
                try ResponseRuleSuggestions.verify(
                    rule, for: draft, passing: latest ?? positive.make(for: draft),
                    failing: negative.make(for: draft))
            }
            do {
                let result = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                try Task.checkCancellation()
                review = result
                checking = false
            } catch {
                if !Task.isCancelled { reset(error.localizedDescription) }
            }
        }
    }
}

/// Check a path without exposing or persisting its resolved value.
struct VerifyCaptureButton: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var request: RequestDraft
    @ViewState private var showing = false
    @ViewState private var selector = ""
    @ViewState private var variable = ""
    @ViewState private var review: VerifiedResponseCapture?
    @ViewState private var error: String?
    @ViewState private var checking = false
    @ViewState private var task: Task<Void, Never>?

    var body: some View {
        Button("Verify a JSON capture", systemImage: "checkmark.seal") {
            selector = ""
            variable = ""
            review = nil
            error = nil
            showing = true
        }
        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
        .sheet(isPresented: $showing) {
            VStack(alignment: .leading, spacing: 14) {
                RillToolHeading(
                    title: "Verify a JSON capture",
                    subtitle: "Test the path on the latest response. No values will be saved.",
                    icon: "arrow.down.to.line", guide: .workflow)
                TextField("JSON path or pointer", text: $selector)
                    .disabled(checking || review != nil)
                TextField("Variable name", text: $variable)
                    .disabled(checking || review != nil)
                if let error { Text(error).foregroundStyle(RillPalette.destructive) }
                if review != nil {
                    Text(
                        "Path resolved locally. Apply adds this capture to the draft. Future successful steps can set the variable for later requests."
                    )
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                RillToolFooter {
                    Spacer()
                    if let review {
                        Button("Apply to draft") {
                            do {
                                guard self.review != nil, store.selection == request.id else {
                                    throw ResponseVerificationError.stale
                                }
                                request = try review.applying(to: request)
                                showing = false
                            } catch { self.error = error.localizedDescription }
                        }.disabled(!store.canEdit || store.running)
                            .buttonStyle(RillButtonStyle(emphasis: .primary))
                    } else {
                        Button("Check path", action: verify)
                            .disabled(checking || selector.isEmpty || variable.isEmpty)
                            .buttonStyle(RillButtonStyle(emphasis: .primary))
                    }
                    Button("Cancel") { showing = false }.keyboardShortcut(.cancelAction)
                }
            }
            .rillDialogFrame(.form, onClose: { showing = false })
            .onReceive(store.$editor.dropFirst()) { _ in showing = false }
            .onReceive(store.$workspace.dropFirst()) { _ in showing = false }
            .onChange(of: store.secretRevision) { showing = false }
            .onChange(of: store.response?.id) { showing = false }
            .onDisappear {
                task?.cancel()
                checking = false
                review = nil
            }
        }
    }

    private func verify() {
        guard let example = store.response, example.requestID == request.id else { return }
        var candidate = ResponseExtraction()
        candidate.selector = selector
        candidate.variable = variable
        let draft = request
        checking = true
        error = nil
        task = Task { [candidate] in
            let worker = Task.detached(priority: .userInitiated) {
                try ResponseRuleSuggestions.verifyCapture(candidate, for: draft, example: example)
            }
            do {
                let checked = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                try Task.checkCancellation()
                review = checked
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            if !Task.isCancelled { checking = false }
        }
    }
}
