import RillCore
import SwiftUI

struct WorkflowEditor: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var request: RequestDraft
    @ViewState private var suggestions = ResponseRuleSuggestions(response: nil)
    @ViewState<String> private var stage = "Rules"
    var body: some View {
        GeometryReader { viewport in
            let available = viewport.size.width - 2 * RillSpacing.section
            let header =
                available >= 810
                ? AnyLayout(HStackLayout(spacing: RillSpacing.section))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            RillScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header {
                        RillSegments(
                            title: "Workflow stage", selection: $stage,
                            options: [
                                ("Rules", available < 424 ? "Rules" : "Rules & extraction"),
                                ("Pre", "Pre-request"),
                                ("Post", "Post-response"),
                            ]
                        )
                        .frame(maxWidth: 428)
                        if let link = request.apiLink {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Toggle(
                                        "Check linked API contract",
                                        isOn: Binding(
                                            get: { request.apiLink?.checkContract ?? false },
                                            set: { request.apiLink?.checkContract = $0 })
                                    ).rillExplain("Check linked API contract")
                                    Button("Unlink API source") { request.apiLink = nil }
                                }
                                Text(link.operationKey).font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle).help(link.operationKey)
                            }
                        }
                    }
                    if stage == "Rules" {
                        rules(width: available)
                    } else {
                        hook
                    }
                }
                .padding(.horizontal, RillSpacing.section).padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: .topLeading)
            }

        }.rillControls(size: .compact)
            // A rule edit invalidates the displayed exchange. Keep only the safe suggestions
            // in this editor so that the companion action is still available after that edit.
            .onChange(of: store.response?.id, initial: true) { _, id in
                guard id != nil, let response = store.response, response.requestID == request.id
                else { return }
                suggestions = ResponseRuleSuggestions(response: response)
            }
            .onChange(of: request) { previous, updated in
                var original = previous
                original.assertions = updated.assertions
                original.extractions = updated.extractions
                if original != updated { suggestions = ResponseRuleSuggestions(response: nil) }
            }
            .onChange(of: store.workspace.selectedEnvironmentID) {
                suggestions = ResponseRuleSuggestions(response: nil)
            }
            .onChange(of: store.secretRevision) {
                suggestions = ResponseRuleSuggestions(response: nil)
            }
    }

    @ViewBuilder private func rules(width: CGFloat) -> some View {
        let assertions = request.assertions ?? []
        let captures = request.extractions ?? []
        VStack(alignment: .leading, spacing: 8) {
            ruleHeader(
                "Assertions", icon: "checkmark.seal", count: assertions.count,
                actionTitle: "Add assertion", width: width
            ) {
                var rule =
                    assertions.isEmpty
                    ? suggestions.assertion ?? ResponseAssertion() : ResponseAssertion()
                rule.id = UUID()
                request.assertions = assertions + [rule]
            } expression: {
                if let rule = suggestions.assertion {
                    expression(
                        rule.kind == .status ? "HTTP status" : rule.selector, equals: rule.expected)
                } else {
                    Text("Check a status, header, body or JSON value").foregroundStyle(.secondary)
                }
            }
            ForEach(Array(assertions.enumerated()), id: \.element.id) { index, rule in
                assertionRow(index, kind: rule.kind, width: width)
            }
            VerifyResponseButton(request: $request)
            if assertions.contains(where: { $0.kind == .jsonEquals }) { jsonHint }
        }
        .rillControlProbe("workflow.assertions")
        Divider()
        VStack(alignment: .leading, spacing: 8) {
            ruleHeader(
                "Capture variables", icon: "arrow.down.to.line", count: captures.count,
                actionTitle: "Capture variable", width: width
            ) {
                var rule =
                    captures.isEmpty
                    ? suggestions.extraction ?? ResponseExtraction() : ResponseExtraction()
                rule.id = UUID()
                request.extractions = captures + [rule]
            } expression: {
                if let rule = suggestions.extraction {
                    expression(rule.selector, capture: rule.variable)
                } else {
                    Text("Reuse a response header or JSON value later in this run").foregroundStyle(
                        .secondary)
                }
            }
            ForEach(Array(captures.enumerated()), id: \.element.id) { index, rule in
                extractionRow(index, kind: rule.kind, width: width)
            }
            if store.response?.requestID == request.id {
                VerifyCaptureButton(request: $request)
            }
            if captures.contains(where: { $0.kind == .json }) { jsonHint }
            if !captures.isEmpty {
                hint(
                    "Missing or invalid values fail the step. Captures apply only after a successful step and leave saved environments unchanged."
                )
            }
        }
        .rillControlProbe("workflow.extractions")
    }

    private func expression(_ source: String, equals: String? = nil, capture: String? = nil)
        -> some View
    {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                Text("Suggested").foregroundStyle(.secondary)
                Divider().frame(height: 16)
                ruleTokens(source, equals: equals, capture: capture)
            }.fixedSize()
            VStack(alignment: .leading, spacing: 4) {
                Text("Suggested").font(.caption).foregroundStyle(.secondary)
                ruleTokens(source, equals: equals, capture: capture)
            }.fixedSize()
        }
    }

    private func ruleTokens(_ source: String, equals: String?, capture: String?) -> some View {
        HStack(spacing: 10) {
            Text(source).foregroundStyle(RillPalette.info)
            if let equals {
                Text("equals").font(.callout).foregroundStyle(.secondary)
                Text(equals).foregroundStyle(Color(nsColor: RillSyntax.amber))
            } else if let capture {
                Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityLabel(
                    "as")
                Text("{{\(capture)}}").foregroundStyle(RillPalette.accent)
            }
        }.font(.system(.body, design: .monospaced).weight(.medium))
    }

    @ViewBuilder private func ruleHeader<Expression: View>(
        _ title: String, icon: String, count: Int, actionTitle: String, width: CGFloat,
        add: @escaping () -> Void, @ViewBuilder expression: () -> Expression
    ) -> some View {
        let action = Label(actionTitle, systemImage: "plus")
            .font(.callout.weight(.medium)).frame(
                minWidth: 138, minHeight: RillControlSize.compact.height
            )
            .background(Color.primary.opacity(0.065), in: Capsule()).overlay {
                RillOutline(shape: Capsule())
            }
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(RillPalette.info).accessibilityHidden(true)
            Text(title).font(.headline).accessibilityAddTraits(.isHeader).rillExplain(title)
            Spacer(minLength: 0)
            if count > 0 {
                Button(action: add) { action }
                    .buttonStyle(RillInlineButtonStyle(radius: 14)).disabled(count >= 128)
                    .rillControlProbe(actionTitle)
            }
        }
        if count == 0 {
            let layout =
                width < 400
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(spacing: 12))
            Button(action: add) {
                layout {
                    expression().frame(maxWidth: .infinity, alignment: .leading)
                    action
                }
                .font(.callout)
                .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 7)
                .background(RillPalette.info.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                .overlay { RillOutline(shape: RoundedRectangle(cornerRadius: 10)) }
                .contentShape(Rectangle())
            }
            .buttonStyle(RillInlineButtonStyle())
            .rillControlProbe(actionTitle)
        }
    }

    private func assertionRow(_ index: Int, kind: AssertionKind, width: CGFloat) -> some View {
        ruleRow(
            "assertion", enabled: assertion(index, \.enabled),
            stacked: width < 510 && (kind == .headerContains || kind == .jsonEquals),
            remove: { request.assertions?.remove(at: index) }
        ) {
            RequestChoice(
                title: "Assertion kind", value: kind.optionTitle,
                selection: assertion(index, \.kind), size: .compact,
                options: AssertionKind.allCases.map { ($0, $0.optionTitle) })
        } fields: {
            switch kind {
            case .status:
                TextField("100–599", text: assertion(index, \.expected))
                    .accessibilityLabel("Expected HTTP status").help(
                        "Expected HTTP status, 100–599")
            case .headerExists:
                TextField("Header name", text: assertion(index, \.selector))
            case .headerContains:
                TextField("Header name", text: assertion(index, \.selector))
                TextField("Text to match", text: assertion(index, \.expected))
            case .bodyContains:
                TextField("Text to match", text: assertion(index, \.expected))
            case .jsonEquals:
                TextField("JSON path", text: assertion(index, \.selector))
                Image(systemName: "equal").foregroundStyle(RillPalette.info).accessibilityHidden(
                    true)
                TextField("Expected JSON", text: assertion(index, \.expected))
            }
        }
    }

    private func extractionRow(_ index: Int, kind: ExtractionKind, width: CGFloat) -> some View {
        ruleRow(
            "extraction", enabled: extraction(index, \.enabled), stacked: width < 510,
            remove: { request.extractions?.remove(at: index) }
        ) {
            RequestChoice(
                title: "Extraction kind", value: kind.optionTitle,
                selection: extraction(index, \.kind), size: .compact,
                options: ExtractionKind.allCases.map { ($0, $0.optionTitle) })
        } fields: {
            TextField(
                kind == .header ? "Header name" : "JSON path", text: extraction(index, \.selector))
            Image(systemName: "arrow.right").foregroundStyle(RillPalette.info).accessibilityLabel(
                "as")
            TextField("Variable name", text: extraction(index, \.variable))
        }
    }

    private func ruleRow<Choice: View, Fields: View>(
        _ name: String, enabled: Binding<Bool>, stacked: Bool, remove: @escaping () -> Void,
        @ViewBuilder choice: () -> Choice, @ViewBuilder fields: () -> Fields
    ) -> some View {
        let layout =
            stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 6))
        let removeButton = Button(action: remove) {
            Image(systemName: "xmark")
        }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
            .help("Remove \(name)").accessibilityLabel("Remove \(name)")
        return layout {
            HStack(spacing: 6) {
                Toggle("Enable \(name)", isOn: enabled).toggleStyle(
                    RillCheckboxStyle(iconOnly: true))
                choice().frame(width: stacked ? nil : 162)
                if stacked { removeButton }
            }
            HStack(spacing: 6) {
                fields()
                if !stacked { removeButton }
            }.font(.system(.callout, design: .monospaced)).textFieldStyle(RillTextFieldStyle())
        }
    }

    private var jsonHint: some View {
        hint("Use a JSON path like $.field[0] or a JSON Pointer like /field/0.")
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var hook: some View {
        let title = stage == "Pre" ? "Pre-request" : "Post-response"
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "curlybraces").foregroundStyle(RillPalette.info)
                Text("Native hook").font(.headline).rillExplain("Native hook")
                Toggle(
                    "Enable this reviewed native hook",
                    isOn: Binding(
                        get: { currentHook.enabled },
                        set: {
                            var hook = currentHook
                            hook.enabled = $0
                            setHook(hook)
                        })
                ).toggleStyle(RillSwitchStyle(iconOnly: true)).labelsHidden()
                Spacer()
                Text("json-operations-v1").font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Text(
                "Only finite JSON operations are supported. JavaScript is unavailable. Hooks run only when enabled. Sources are plain text and may contain secrets. Imported hooks start disabled."
            ).font(.caption).foregroundStyle(.secondary)
            CodeEditor(
                text: Binding(
                    get: { currentHook.source },
                    set: {
                        var hook = currentHook
                        hook.source = $0
                        setHook(hook)
                    }), contentType: "application/json", completions: [],
                label: "\(title) hook",
                requestHeader: .init(
                    title: title, icon: "chevron.left.forwardslash.chevron.right",
                    format: ("Format JSON", formatHook))
            ).id(stage).frame(minHeight: 180, maxHeight: .infinity)
            Text(
                #"Example: [{"op":"uuid","name":"nonce"},{"op":"header","name":"X-Nonce","value":"{{nonce}}"}]"#
            ).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
        }
    }
    private func formatHook() {
        store.attempt {
            var hook = currentHook
            hook.source = try JSONTextFormatter.pretty(hook.source)
            try HookRuntime.validateStorage(hook)
            setHook(hook)
        }
    }
    private var currentHook: RequestHook {
        (stage == "Pre" ? request.preHook : request.postHook) ?? RequestHook()
    }
    private func setHook(_ hook: RequestHook) {
        if stage == "Pre" { request.preHook = hook } else { request.postHook = hook }
    }
    private func assertion<T>(_ index: Int, _ key: WritableKeyPath<ResponseAssertion, T>)
        -> Binding<T>
    {
        Binding(
            get: {
                (request.assertions?.indices.contains(index) == true
                    ? request.assertions![index] : ResponseAssertion())[keyPath: key]
            },
            set: {
                if request.assertions?.indices.contains(index) == true {
                    request.assertions?[index][keyPath: key] = $0
                }
            })
    }
    private func extraction<T>(_ index: Int, _ key: WritableKeyPath<ResponseExtraction, T>)
        -> Binding<T>
    {
        Binding(
            get: {
                (request.extractions?.indices.contains(index) == true
                    ? request.extractions![index] : ResponseExtraction())[keyPath: key]
            },
            set: {
                if request.extractions?.indices.contains(index) == true {
                    request.extractions?[index][keyPath: key] = $0
                }
            })
    }
}

extension AssertionKind {
    var optionTitle: String {
        switch self {
        case .status: "Status"
        case .headerExists: "Header exists"
        case .headerContains: "Header contains"
        case .bodyContains: "Body contains"
        case .jsonEquals: "JSON equals"
        }
    }
}

private extension ExtractionKind {
    var optionTitle: String { self == .header ? "Header" : "JSON" }
}
