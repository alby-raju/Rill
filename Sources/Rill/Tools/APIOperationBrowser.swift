import RillCore
import SwiftUI

struct APIOperationBrowser: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState private var query = ""
    @ViewState private var selectedKey: String?
    let definition: APIDefinition
    let refreshing: UUID?
    let report: APIOperationTest?
    let changeSource: () -> Void
    let check: (String, Exchange?) -> Void
    let reviewOne: (String) -> Void
    let reviewAll: () -> Void
    let createMocks: () -> Void

    private var matches: [APIOperation] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return definition.operations }
        return definition.operations.filter {
            $0.key.localizedCaseInsensitiveContains(text)
                || $0.operationID?.localizedCaseInsensitiveContains(text) == true
                || $0.request.name.localizedCaseInsensitiveContains(text)
                || $0.group.localizedCaseInsensitiveContains(text)
        }
    }

    var body: some View {
        let visible = matches
        let selected = visible.first { $0.key == selectedKey } ?? visible.first
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: RillSpacing.controls) {
                Button("Change source", systemImage: "chevron.left", action: changeSource)
                Text(verbatim: definition.source.title).font(.headline).lineLimit(1).help(
                    definition.source.title)
                Text("\(definition.source.version) · \(definition.operations.count) operations")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("Generate mocks", systemImage: "server.rack", action: createMocks)
                    .disabled(
                        definition.operations.isEmpty || !store.canEdit
                            || (store.workspace.mockProjects?.count ?? 0) >= 16
                    )
                    .help(
                        "Create a local project with editable routes for documented 2xx responses.")
                Button(
                    refreshing == nil ? "Review full import…" : "Review full refresh…",
                    action: reviewAll)
            }
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    RillSearchField(
                        "Find a path, tag or operation ID", text: $query,
                        status: "\(visible.count)")
                    RillScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(visible, id: \.key) { item in
                                row(item, selected: item.key == selected?.key)
                            }
                        }
                    }
                }.padding(10).frame(width: 348).rillToolPanel()
                if let selected {
                    details(selected).id(selected.key)
                } else {
                    RillToolEmpty(
                        title: definition.operations.isEmpty
                            ? "No supported operations" : "No matches",
                        detail: definition.operations.isEmpty
                            ? "Check the HTTP methods in the paths section of the definition."
                            : "Try a method, path, tag or operation ID.",
                        icon: "magnifyingglass"
                    ).rillToolPanel()
                }
            }
        }
    }

    private func row(_ item: APIOperation, selected: Bool) -> some View {
        let method = item.request.method
        return Button {
            selectedKey = item.key
        } label: {
            HStack(spacing: 8) {
                Text(method.rawValue).font(.callout.monospaced().bold())
                    .foregroundStyle(methodColor(method))
                    .frame(width: 65).padding(.vertical, 4)
                    .background(methodColor(method).opacity(0.11), in: Capsule())
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: String(item.key.dropFirst(method.rawValue.count + 1)))
                        .font(.callout.monospaced().weight(.medium)).lineLimit(1)
                        .truncationMode(.middle)
                    Text(verbatim: item.operationID ?? item.request.name)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if !item.gaps.isEmpty {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
                        .accessibilityLabel("Review setup")
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .row))
        .background(
            selected ? methodColor(method).opacity(0.105) : .clear,
            in: RoundedRectangle(cornerRadius: 12)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12).stroke(
                methodColor(method).opacity(selected ? 0.30 : 0))
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(item.key)
        .rillControlProbe("api.row." + item.key)
    }

    private func details(_ item: APIOperation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                RequestMethodBadge(method: item.request.method.rawValue)
                Text(verbatim: item.request.name).font(.headline).lineLimit(1)
                    .help(item.request.name)
                Spacer()
                if !item.request.expectedStatus.isEmpty {
                    RillToolStatus(title: "HTTP " + item.request.expectedStatus)
                }
            }
            HStack(spacing: RillSpacing.controls) {
                Button("Check example", systemImage: "checkmark.seal") { check(item.key, nil) }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .rillControlProbe("api.example")
                Button("Check current response") {
                    guard let response = store.response else { return }
                    check(item.key, response)
                }
                .disabled(store.response == nil)
                .help(
                    store.response == nil
                        ? "Select a response in the Workbench first."
                        : "Compare the Workbench response with this operation, regardless of its URL."
                )
                .rillControlProbe("api.response")
                Spacer()
                Label("Offline", systemImage: "network.slash")
                    .font(.caption).foregroundStyle(.secondary)
            }
            RillScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let report, report.operationKey == item.key,
                        report.responseID == nil || report.responseID == store.response?.id
                    {
                        results(report)
                    } else {
                        Text(
                            "Check a generated request and sample reply, or compare the current response against this operation. Both checks run offline."
                        )
                        .font(.callout).foregroundStyle(.secondary)
                    }
                    Divider()
                    Text(verbatim: item.key).font(.body.monospaced()).textSelection(.enabled)
                    Text(verbatim: item.group + (item.operationID.map { " · " + $0 } ?? ""))
                        .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    if item.request.url.hasPrefix("{{base_url}}") {
                        Label(
                            "Set base_url in your environment before sending.", systemImage: "globe"
                        )
                        .font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(Array(item.gaps.enumerated()), id: \.offset) { gap in
                        Label(gap.element, systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(Array(definition.warnings.enumerated()), id: \.offset) { warning in
                        Text(verbatim: warning.element).font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 8)
            }
            Divider()
            linkedActions(item)
        }.padding(RillSpacing.section)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .rillToolPanel()
    }

    private func results(_ report: APIOperationTest) -> some View {
        let passed = report.checks.filter(\.passed).count
        let kind = report.responseID == nil ? "Example" : "Current response"
        let status = report.status.map { " · HTTP \($0)" } ?? ""
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(kind)\(status) · \(passed) of \(report.checks.count) checks passed")
                .font(.callout.weight(.semibold))
                .foregroundStyle(report.passed ? RillPalette.accent : RillPalette.destructive)
                .rillControlProbe(report.passed ? "api.passed" : "api.failed")
            ForEach(report.checks) { check in
                Label {
                    Text(check.title).font(.callout)
                } icon: {
                    Image(systemName: check.passed ? "checkmark.circle" : "xmark.circle")
                        .foregroundStyle(
                            check.passed ? RillPalette.accent : RillPalette.destructive)
                }.accessibilityValue(check.passed ? "Passed" : "Failed")
            }
            if report.passed
                && !report.checks.contains(where: { $0.title == "Contract response schema" })
            {
                Text("No response body schema was checked.").font(.caption).foregroundStyle(
                    .secondary)
            }
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(
                (report.passed ? RillPalette.accent : RillPalette.destructive).opacity(0.07),
                in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private func linkedActions(_ item: APIOperation) -> some View {
        if let id = refreshing,
            store.workspace.apiDefinitions?.first(where: { $0.id == id })?.snapshot
                == definition.source.snapshot,
            let request = store.workspace.requests.first(where: {
                $0.apiLink?.sourceID == id && $0.apiLink?.operationKey == item.key
            })
        {
            HStack(spacing: RillSpacing.controls) {
                Button("Open saved request", systemImage: "arrow.up.right") {
                    store.selection = request.id
                    dismiss()
                }
                if request.apiLink?.checkContract == true {
                    TestWithAIButton {
                        store.testInChat(request.id)
                        dismiss()
                    }
                } else {
                    Text("Contract checks are off.").font(.callout).foregroundStyle(.secondary)
                }
            }
        } else if refreshing == nil {
            HStack(spacing: RillSpacing.controls) {
                Button("Review one request…") { reviewOne(item.key) }
                Text(
                    "Apply to open it in the Workbench with contract checks. The full source is saved."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Text(
                "Review the full refresh to update linked requests. Existing local edits are kept."
            )
            .font(.callout).foregroundStyle(.secondary)
        }
    }
}
