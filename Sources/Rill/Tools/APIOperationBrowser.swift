import RillCore
import SwiftUI

extension APIImportSummary {
    var reviewLabel: String {
        "\(ready) ready · \(warnings) with warnings · \(needsSetup) need setup · \(skipped) skipped"
    }
}

struct APIOperationBrowser: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState private var query = ""
    @ViewState private var selectedKey: String?
    @ViewState private var showingNotes = false
    let definition: APIDefinition
    let sample: Bool
    let refreshing: UUID?
    let report: APIOperationTest?
    let download: APIDownloadAccess?
    let changeSource: () -> Void
    @ViewState private var edits: [String: APIRequestSetup] = [:]
    @ViewState private var problem: String?
    let clearReport: () -> Void
    let check: (APIDefinition, String, Exchange?) -> Void
    @ViewState private var pending: APIDefinition?
    @ViewState private var single = false
    @ViewState private var missingCount = 0
    @ViewState private var address = ""
    @ViewState private var anchorKey: String?
    let review: (APIDefinition, Bool, APIImportAccess?) -> Void
    let reviewAll: () -> Void
    let createMocks: () -> Void

    private var offersBulkSetup: Bool {
        !sample && refreshing == nil && definition.operations.count > 1
    }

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
        if let pending {
            APIImportAccessView(
                definition: pending, download: download,
                environmentID: store.workspace.selectedEnvironmentID,
                back: {
                    self.pending = nil
                    problem = nil
                },
                review: { access in review(pending, single, access) })
        } else if missingCount > 0 {
            VStack(alignment: .leading, spacing: 14) {
                Button("Requests", systemImage: "chevron.left") {
                    missingCount = 0
                    problem = nil
                }
                Text("Where should these requests go?").font(.headline)
                Text(
                    "The spec leaves out the server for \(missingCount) requests. Enter your test server once. Rill keeps any path prefix from the spec when you enter just the host."
                )
                TextField("https://test.example.com or localhost:8080", text: $address)
                    .accessibilityLabel("Test server")
                if let problem { ToolProblem(message: problem) }
                HStack {
                    Button("Continue") { startAll(anchorKey, missingServer: address) }
                        .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .buttonStyle(RillButtonStyle(emphasis: .primary))
                    Button("Leave missing addresses for later") {
                        startAll(anchorKey, skipMissing: true)
                    }
                }
                Spacer()
            }.padding(12)
        } else {
            browser
        }
    }

    @ViewBuilder private var browser: some View {
        let visible = matches
        let selected =
            visible.first { $0.key == selectedKey }
            ?? (!sample && refreshing == nil ? visible.first : nil) ?? visible.first {
                $0.request.method == .GET && $0.gaps.isEmpty && !$0.needsAuthentication
            } ?? visible.first { $0.request.method == .GET } ?? visible.first
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: RillSpacing.controls) {
                Button("Change source", systemImage: "chevron.left", action: changeSource)
                Text(verbatim: definition.source.title).font(.headline).lineLimit(1).help(
                    definition.source.title)
                let standard = definition.source.version == "2.0" ? "Swagger" : "OpenAPI"
                Text("\(standard) \(definition.source.version)").font(.caption).foregroundStyle(
                    .secondary
                )
                .lineLimit(1).padding(.horizontal, 8).padding(.vertical, 4)
                .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                Spacer()
                Button("Generate mocks", systemImage: "server.rack", action: createMocks)
                    .disabled(
                        definition.operations.isEmpty || !store.canEdit
                            || (store.workspace.mockProjects?.count ?? 0) >= 16
                    )
                    .help(
                        "Create a local project with editable routes for documented 2xx responses.")
                if refreshing != nil {
                    Button("Review full refresh", action: reviewAll)
                        .disabled(definition.operations.isEmpty && !definition.skipped.isEmpty)
                }
            }
            if !definition.skipped.isEmpty
                || definition.operations.contains(where: { !$0.parameterIssues.isEmpty })
            {
                Label(definition.summary.reviewLabel, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    RillSearchField("Find a request", text: $query, status: "\(visible.count)")
                        .help("Filter by method, path, tag or operation ID.")
                    requestList(visible, selected: selected?.key)
                }.padding(12).frame(width: 325).rillToolPanel()
                if let selected {
                    details(selected).id(selected.key)
                } else {
                    RillToolEmpty(
                        title: definition.operations.isEmpty
                            ? "No supported operations" : "No matches",
                        detail: definition.operations.isEmpty
                            ? (definition.warnings.dropFirst().first
                                ?? "Check the HTTP methods in the paths section of the definition.")
                            : "Try a method, path, tag or operation ID.",
                        icon: "magnifyingglass"
                    ).rillToolPanel()
                }
            }
            if offersBulkSetup {
                RillToolFooter {
                    Label(
                        "Review access once and import the full spec. No requests will be sent.",
                        systemImage: "square.stack.3d.up"
                    )
                    .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button(
                        "Set up all \(definition.operations.count) requests",
                        systemImage: "square.and.arrow.down"
                    ) {
                        startAll(selected?.key)
                    }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .disabled(!store.canEdit)
                    .help(
                        "Check every request, including any hidden by the filter, and review sign-in before importing."
                    )
                    .rillControlProbe("api.setupAll")
                }
            }
        }
        .onChange(of: selected?.key) { problem = nil }
    }

    private func requestList(_ visible: [APIOperation], selected: String?) -> some View {
        let groups = Dictionary(grouping: visible, by: \.group)
        var seen = Set<String>()
        let names = visible.map(\.group).filter { seen.insert($0).inserted }
        return ScrollViewReader { proxy in
            RillScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(names, id: \.self) { name in
                        Text(verbatim: name.prefix(1).uppercased() + name.dropFirst())
                            .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                            .lineLimit(1).help(name).accessibilityAddTraits(.isHeader)
                            .padding(.leading, 10).padding(.top, 9).padding(.bottom, 5)
                        ForEach(groups[name] ?? [], id: \.key) { item in
                            row(item, selected: item.key == selected).id(item.key)
                        }
                    }
                }.padding(.trailing, 5)
            }.onChange(of: selected) { _, key in
                if let key { proxy.scrollTo(key) }
            }
        }
    }

    private func row(_ item: APIOperation, selected: Bool) -> some View {
        let method = item.request.method
        return Button {
            problem = nil
            selectedKey = item.key
        } label: {
            HStack(spacing: 10) {
                Text(method.rawValue).font(.callout.monospaced().bold())
                    .foregroundStyle(methodColor(method))
                    .frame(width: 60).padding(.vertical, 4)
                    .background(
                        methodColor(method).opacity(0.11), in: RoundedRectangle(cornerRadius: 8))
                Text(verbatim: String(item.key.dropFirst(method.rawValue.count + 1)))
                    .font(.callout.monospaced().weight(.medium)).lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }.padding(.horizontal, 9).frame(height: 37).contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle(radius: 10))
        .background(.primary.opacity(selected ? 0.085 : 0), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(item.request.name)
        .help(
            [item.key, item.request.name, item.operationID].compactMap { $0 }.joined(
                separator: "\n")
        )
        .rillControlProbe("api.row." + item.key)
    }

    private func details(_ item: APIOperation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: item.request.name).font(
                        .system(size: 20, weight: .bold, design: .rounded)
                    )
                    .lineLimit(2).help(item.request.name)
                    if let id = item.operationID {
                        HStack(spacing: 6) {
                            Text("Operation ID").foregroundStyle(.secondary).rillExplain(
                                "Operation ID")
                            Text(verbatim: id).monospaced().lineLimit(1).help(id).textSelection(
                                .enabled)
                        }.font(.callout)
                    }
                }
                Spacer()
                Button {
                    showingNotes.toggle()
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
                .buttonStyle(.plain).accessibilityLabel("Spec and setup notes").help(
                    "Show all spec and setup notes"
                )
                .popover(isPresented: $showingNotes) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Spec and setup notes").font(.headline)
                            ForEach(
                                Array((item.gaps + definition.warnings).enumerated()), id: \.offset
                            ) { entry in
                                Text(verbatim: entry.element).fixedSize(
                                    horizontal: false, vertical: true)
                            }
                        }.padding().frame(width: 350, alignment: .leading)
                    }.frame(width: 350, height: 260)
                }
            }
            RillScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let report, report.operationKey == item.key,
                        report.responseID == nil || report.responseID == store.response?.id
                    {
                        results(report)
                    }
                    if refreshing == nil {
                        APIRequestSetupView(
                            item: item, setup: binding(item), source: definition.source.location)
                    } else {
                        Text(verbatim: item.request.url).font(.callout.monospaced()).textSelection(
                            .enabled)
                    }
                    responseSection(item)
                    // Keep unresolved fields and unsupported features visible. The setup
                    // rows above already explain generated bodies, sign-in and status.
                    ForEach(Array(setupNotes(item).enumerated()), id: \.offset) { note in
                        Label(note.element, systemImage: "info.circle").font(.callout)
                    }
                    ForEach(Array(definition.warnings.dropFirst().enumerated()), id: \.offset) {
                        warning in
                        Text(verbatim: warning.element).font(.callout)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 8)
            }
            Divider()
            if let problem { ToolProblem(message: problem) }
            linkedActions(item)
        }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .rillToolPanel()
    }

    private func setupNotes(_ item: APIOperation) -> [String] {
        item.gaps.filter { gap in
            if gap.hasPrefix("No concrete documented success status") { return false }
            guard refreshing == nil else { return true }
            if item.bodySource != nil && gap.hasPrefix("Review generated required body parameter:")
            {
                return false
            }
            if !item.signIns.isEmpty
                && (gap.hasPrefix("Configure credentials for security scheme:")
                    || gap.hasPrefix("OAuth/OpenID metadata"))
            {
                return false
            }
            return true
        }
    }

    @ViewBuilder private func responseSection(_ item: APIOperation) -> some View {
        let status = item.request.expectedStatus
        let description =
            item.soleResponseCode.map {
                "The spec lists only HTTP \($0). No success code is defined."
            }
            ?? "The spec doesn’t list a specific success code."
        APISetupLine(
            "Expected response", icon: "checkmark.rectangle",
            detail: status.isEmpty ? description : "HTTP " + status, guide: .expectedResponse)
        Divider()
        if status.isEmpty {
            // Prefer the read operation for this resource over a list/filter endpoint.
            let path = item.key.drop { $0 != " " }.dropFirst()
            let reads = definition.operations.filter {
                $0.group == item.group && $0.request.method == .GET
                    && !$0.request.expectedStatus.isEmpty
            }
            let alternative =
                reads.first { $0.key == "GET " + path }
                ?? reads.first { $0.key.hasPrefix("GET " + path + "/{") }
                ?? reads.first ?? definition.operations.first { !$0.request.expectedStatus.isEmpty }
            APISetupLine(
                "Offline example", icon: "doc.text.magnifyingglass",
                detail: "A sample needs a documented success response.", guide: .offlineExample)
            if let alternative {
                Button("View " + alternative.key, systemImage: "arrow.right") {
                    query = ""
                    selectedKey = alternative.key
                }.buttonStyle(RillInlineButtonStyle()).foregroundStyle(RillPalette.accent)
                    .lineLimit(1).padding(.leading, 34).help(
                        "Open this request without sending it."
                    )
                    .rillControlProbe("api.alternative")
            }
        }
        HStack(spacing: RillSpacing.controls) {
            if !status.isEmpty {
                Button("Check example", systemImage: "checkmark.seal") {
                    prepare(item, offline: true)
                }
                .buttonStyle(RillButtonStyle(emphasis: sample ? .primary : .secondary))
                .rillControlProbe("api.example").help(
                    "Check a local sample without sending a request.")
                if store.response == nil {
                    Text("Uses sample data on this Mac.").font(.callout).foregroundStyle(.secondary)
                }
                RillGuideButton(.offlineExample)
            }
            if let response = store.response {
                Button("Check current response") { check(definition, item.key, response) }
                    .help(
                        "Compare the Workbench response with this operation, regardless of its URL."
                    )
                    .rillControlProbe("api.response")
            }
        }
    }

    private func binding(_ item: APIOperation) -> Binding<APIRequestSetup> {
        Binding(
            get: { edits[item.key] ?? APIRequestSetup(item) },
            set: {
                edits[item.key] = $0
                clearReport()
                problem = nil
            })
    }

    private func prepare(_ item: APIOperation, offline: Bool) {
        problem = nil
        do {
            var setup = binding(item).wrappedValue
            if offline {
                setup.authProfileID = nil
                setup.tlsProfileID = nil
                if setup.server.hasPrefix("{{base_url}}") {
                    setup.server = setup.server.replacingOccurrences(
                        of: "{{base_url}}", with: "https://example.invalid")
                }
            }
            let configured = try definition.preparedExample(
                setup, profiles: store.workspace.authProfiles ?? [],
                tlsProfiles: store.workspace.tlsProfiles ?? [])
            if offline {
                check(configured, item.key, nil)
            } else {
                begin(try configured.exampleImport(for: item.key), single: true)
            }
        } catch { problem = error.localizedDescription }
    }

    private func begin(_ api: APIDefinition, single: Bool) {
        let choices = APIImportAccess(api)
        if choices.origins.isEmpty {
            review(api, single, nil)
        } else {
            self.single = single
            pending = api
        }
    }

    private func startAll(
        _ selection: String?, missingServer: String? = nil, skipMissing: Bool = false
    ) {
        do {
            problem = nil
            let configured = try definition.preparedImport(
                edits: edits, selected: selection, missingServer: missingServer)
            let unresolved = configured.operations.filter {
                $0.request.url.hasPrefix("{{base_url}}")
            }.count
            if unresolved > 0 && !skipMissing {
                anchorKey = selection
                missingCount = unresolved
                return
            }
            missingCount = 0
            begin(configured, single: false)
        } catch { problem = error.localizedDescription }
    }

    private func results(_ report: APIOperationTest) -> some View {
        // Never treat missing credentials as authenticated. Show this expected
        // offline limitation separately from a request or response mismatch.
        let checks = report.checks.filter {
            !(report.responseID == nil && !$0.passed
                && $0.title.hasPrefix("Contract security presence"))
        }
        let skipped = checks.count != report.checks.count
        let passed = checks.filter(\.passed).count
        let mismatch = passed != checks.count
        let kind = report.responseID == nil ? "Offline example" : "Current response"
        let status = report.status.map { "HTTP \($0)" }
        let tone = mismatch ? RillPalette.destructive : RillPalette.accent
        let probe = mismatch ? "api.failed" : (skipped ? "api.partial" : "api.passed")
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(kind)
                if let status { Text(status).monospacedDigit() }
                Spacer()
                Text("\(passed) of \(checks.count) checks passed")
            }
            .font(.callout.weight(.semibold)).foregroundStyle(tone)
            .rillControlProbe(probe)
            ForEach(checks) { check in
                Label {
                    Text(check.title).font(.callout)
                } icon: {
                    Image(systemName: check.passed ? "checkmark.circle" : "xmark.circle")
                        .foregroundStyle(
                            check.passed ? RillPalette.accent : RillPalette.destructive)
                }.accessibilityValue(check.passed ? "Passed" : "Failed")
            }
            if skipped {
                Label(
                    "Sign-in wasn’t tested offline. Set up credentials before sending.",
                    systemImage: "key.horizontal"
                )
                .font(.callout).foregroundStyle(.secondary)
            }
            if !mismatch
                && !report.checks.contains(where: { $0.title == "Contract response schema" })
            {
                Text("No response body schema was checked.").font(.caption).foregroundStyle(
                    .secondary)
            }
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(
                tone.opacity(0.07),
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
        } else if sample {
            HStack {
                Text("This example uses a fictional server. Open your own spec to test a live API.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Open my spec", systemImage: "folder", action: changeSource)
                    .rillControlProbe("api.own")
            }
        } else if refreshing == nil {
            HStack(spacing: RillSpacing.controls) {
                Label("Only Send contacts the API.", systemImage: "paperplane")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Set up this request", systemImage: "arrow.right") {
                    prepare(item, offline: false)
                }
                .buttonStyle(RillButtonStyle(emphasis: offersBulkSetup ? .secondary : .primary))
                .help(
                    "Review sign-in and certificates before saving. The spec and request body are saved in plain text."
                )
            }
        } else {
            Text(
                "Review the full refresh to update linked requests. Existing local edits are kept."
            )
            .font(.callout).foregroundStyle(.secondary)
        }
    }
}
