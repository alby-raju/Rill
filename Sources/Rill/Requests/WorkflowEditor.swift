import RillCore
import SwiftUI

struct WorkflowEditor: View {
    @Binding var request: RequestDraft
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
                                ("Rules", available < 400 ? "Rules" : "Rules & extraction"),
                                ("Pre", "Pre-request"),
                                ("Post", "Post-response"),
                            ]
                        )
                        .frame(maxWidth: 460)
                        if let link = request.apiLink {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Toggle(
                                        "Check linked API contract",
                                        isOn: Binding(
                                            get: { request.apiLink?.checkContract ?? false },
                                            set: { request.apiLink?.checkContract = $0 }))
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
    }

    private func rules(width: CGFloat) -> some View {
        let columns = width >= 680
        let panelWidth = columns ? (width - 12) / 2 : width
        let layout =
            columns
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 10) {
                ruleHeader(
                    "Assertions", icon: "checkmark.seal", count: request.assertions?.count ?? 0,
                    actionTitle: "Add assertion"
                ) {
                    if request.assertions == nil { request.assertions = [] }
                    request.assertions?.append(ResponseAssertion())
                }
                if (request.assertions ?? []).isEmpty {
                    hint("Check the response status, headers, body or a JSON value.")
                }
                ForEach(Array((request.assertions ?? []).enumerated()), id: \.element.id) {
                    index, rule in
                    assertionRow(index, kind: rule.kind, width: panelWidth)
                }
                if request.assertions?.contains(where: { $0.kind == .jsonEquals }) == true {
                    jsonHint
                }
            }
            .padding(12)
            .frame(
                maxWidth: .infinity, maxHeight: columns ? .infinity : nil, alignment: .topLeading
            )
            .rillToolPanel()
            .rillControlProbe("workflow.assertions")
            VStack(alignment: .leading, spacing: 10) {
                ruleHeader(
                    "Capture variables", icon: "arrow.down.doc",
                    count: request.extractions?.count ?? 0,
                    actionTitle: "Add extraction"
                ) {
                    if request.extractions == nil { request.extractions = [] }
                    request.extractions?.append(ResponseExtraction())
                }
                if (request.extractions ?? []).isEmpty {
                    hint("Reuse a header or JSON value in later steps of this run.")
                }
                ForEach(Array((request.extractions ?? []).enumerated()), id: \.element.id) {
                    index, rule in
                    extractionRow(index, kind: rule.kind, width: panelWidth)
                }
                if request.extractions?.contains(where: { $0.kind == .json }) == true {
                    jsonHint
                }
                if request.extractions?.isEmpty == false {
                    hint(
                        "Missing or invalid values fail the step. Captures apply only after a successful step and leave saved environments unchanged."
                    )
                }
            }
            .padding(12)
            .frame(
                maxWidth: .infinity, maxHeight: columns ? .infinity : nil, alignment: .topLeading
            )
            .rillToolPanel()
            .rillControlProbe("workflow.extractions")
        }
        // Match the taller card in the scroll view, even as rules and guidance change.
        .fixedSize(horizontal: false, vertical: columns)
    }

    private func ruleHeader(
        _ title: String, icon: String, count: Int, actionTitle: String, add: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(RillPalette.accent).accessibilityHidden(true)
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            if count > 0 { countBadge(count) }
            Spacer(minLength: 0)
            Button(action: add) {
                ViewThatFits(in: .horizontal) {
                    Label(actionTitle, systemImage: "plus").fixedSize()
                    Label("Add", systemImage: "plus").fixedSize()
                }
            }.accessibilityLabel(actionTitle).help(actionTitle).disabled(count >= 128)
                .rillControlProbe(actionTitle)
        }
    }

    private func assertionRow(_ index: Int, kind: AssertionKind, width: CGFloat) -> some View {
        ruleRow(
            "assertion", enabled: assertion(index, \.enabled),
            stacked: width < 510 && (kind == .headerContains || kind == .jsonEquals),
            remove: { request.assertions?.remove(at: index) }
        ) {
            RillSelect(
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
                TextField("Expected JSON", text: assertion(index, \.expected))
            }
        }
    }

    private func extractionRow(_ index: Int, kind: ExtractionKind, width: CGFloat) -> some View {
        ruleRow(
            "extraction", enabled: extraction(index, \.enabled), stacked: width < 510,
            remove: { request.extractions?.remove(at: index) }
        ) {
            RillSelect(
                title: "Extraction kind", value: kind.optionTitle,
                selection: extraction(index, \.kind), size: .compact,
                options: ExtractionKind.allCases.map { ($0, $0.optionTitle) })
        } fields: {
            TextField(
                kind == .header ? "Header name" : "JSON path", text: extraction(index, \.selector))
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
            Image(systemName: "minus.circle")
        }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
            .help("Remove \(name)").accessibilityLabel("Remove \(name)")
        return layout {
            HStack(spacing: 6) {
                Toggle("Enable \(name)", isOn: enabled).toggleStyle(
                    RillCheckboxStyle(iconOnly: true))
                choice().frame(width: stacked ? nil : 136)
                if stacked { removeButton }
            }
            HStack(spacing: 6) {
                fields()
                if !stacked { removeButton }
            }
        }
    }

    private var jsonHint: some View {
        hint("Use a JSON path like $.field[0] or a JSON Pointer like /field/0.")
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func countBadge(_ count: Int) -> some View {
        Text("\(count)").font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(.secondary).padding(.horizontal, 6).padding(.vertical, 2)
            .background(.secondary.opacity(0.1), in: Capsule())
    }

    private var hook: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(
                "Enable this reviewed native hook",
                isOn: Binding(
                    get: { currentHook.enabled },
                    set: {
                        var hook = currentHook
                        hook.enabled = $0
                        setHook(hook)
                    }))
            Text(
                "json-operations-v1: finite JSON operations; JavaScript is unsupported. Hooks run only when enabled. Sources are plain text and may contain secrets. Imported hooks start disabled."
            ).font(.caption).foregroundStyle(.secondary)
            CodeEditor(
                text: Binding(
                    get: { currentHook.source },
                    set: {
                        var hook = currentHook
                        hook.source = $0
                        setHook(hook)
                    }), contentType: "application/json", completions: [],
                label: stage == "Pre" ? "Pre-request hook" : "Post-response hook"
            ).frame(minHeight: 180, maxHeight: .infinity)
            Text(
                #"Example: [{"op":"uuid","name":"nonce"},{"op":"header","name":"X-Nonce","value":"{{nonce}}"}]"#
            ).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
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

private extension AssertionKind {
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
