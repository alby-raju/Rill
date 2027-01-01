import RillCore
import SwiftUI

private extension RequestImportFinding {
    var repair: String? {
        switch self {
        case .missingUpload, .uploadReference: "Select the local file in Body before sending."
        case .scriptsDisabled, .scriptsOmitted:
            "Review script behavior and recreate required checks in Checks or Workflow."
        case .hooksDisabled: "Review each operation in Workflow before enabling it."
        case .transportOmitted: "Check redirect settings and choose verified trust in Auth."
        case .credentialOmitted: "Choose a local profile in Auth."
        case .credentialStaged: "Review the destination before applying credentials."
        case .clientIdentity: "Select a Keychain identity in TLS profiles."
        case .examplesOmitted: "Keep the original export for response examples."
        case .introspectionOff: "Review the endpoint before fetching the GraphQL schema."
        case .remapped, .sourceRemapped: nil
        }
    }
}

struct DefinitionReview: View {
    let plan: APIImportPlan
    let refreshing: Bool
    let finish: (NSApplication.ModalResponse) -> Void

    private func description(_ state: APIDrift) -> String {
        switch state {
        case .locallyEdited: "Local edits"
        case .configurationOnly: "Configuration only"
        default: state.rawValue.capitalized
        }
    }

    private func tint(_ state: APIDrift) -> Color {
        switch state {
        case .added: RillPalette.accent
        case .changed, .configurationOnly: .blue
        case .removed: RillPalette.destructive
        case .locallyEdited: .orange
        case .unchanged: .secondary
        }
    }

    private func operation(_ change: APIDriftItem, use: APIDriftReview?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(description(change.state)).font(.callout.weight(.semibold))
                .foregroundStyle(tint(change.state))
                .frame(width: 120, alignment: .leading)
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: String(change.key.prefix(300)))
                    .font(.system(.callout, design: .monospaced))
                    .fixedSize(horizontal: false, vertical: true)
                if let use, use.linkedRequestID != nil || !use.mocks.isEmpty {
                    let checks = "\(use.enabledChecks) checks · \(use.captureIDs.count) captures"
                    let contract = use.contractEnabled ? " · contract enabled" : ""
                    let removed = use.definitionState == .removed && !use.mocks.isEmpty
                    let routes =
                        removed
                        ? " · \(use.mocks.count) mock routes lose their operation"
                        : " · \(use.mocks.count) linked mock routes"
                    Text(checks + contract + routes)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(removed ? RillPalette.destructive : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        let counts = Dictionary(grouping: plan.changes, by: \.state).map {
            "\(description($0.key)) · \($0.value.count)"
        }.sorted().joined(separator: "   ")
        let uses = Dictionary(uniqueKeysWithValues: plan.review.map { ($0.key, $0) })
        let changes = plan.changes.prefix(300)
        let warnings = plan.warnings.prefix(30).map { String($0.prefix(500)) }
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            RillToolHeading(
                title: refreshing ? "Review definition refresh" : "Import API definition",
                subtitle: counts, icon: "square.and.arrow.down", guide: .api)
            Text(
                "Rill keeps your local edits and unlinks edited requests removed from the definition. Source snapshots and examples remain in plain text."
            )
            .fixedSize(horizontal: false, vertical: true)
            RillScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if !warnings.isEmpty {
                        Label(
                            "Review warnings · \(plan.warnings.count)", systemImage: "info.circle"
                        )
                        .font(.headline).accessibilityAddTraits(.isHeader)
                        ForEach(warnings.indices, id: \.self) { index in
                            Text(verbatim: warnings[index]).lineSpacing(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if warnings.count < plan.warnings.count {
                            Text("Showing the first \(warnings.count) warnings.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Divider()
                    }
                    Label("Operations · \(plan.changes.count)", systemImage: "list.bullet")
                        .font(.headline).accessibilityAddTraits(.isHeader)
                    if changes.count < plan.changes.count {
                        Text(
                            "Showing the first \(changes.count) operations. Applying this plan includes all operations."
                        )
                        .font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(changes, id: \.key) { change in
                        Divider()
                        operation(change, use: uses[change.key])
                    }
                }.textSelection(.enabled).padding(RillSpacing.section)
            }.rillToolPanel()
            RillToolFooter {
                Spacer()
                Button(refreshing ? "Apply Changes" : "Import Definition") { finish(.OK) }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                Button("Cancel") { finish(.cancel) }.keyboardShortcut(.cancelAction)
            }
        }
        .rillDialogFrame(.review, scrolling: true, onClose: { finish(.cancel) })
    }
}

/// Only the bounded, sanitized preview reaches this view. The user must explicitly apply
/// the reviewed plan, even when Return advanced the preceding destination picker.
struct ImportReview: View {
    let format: String
    let destination: String
    let preview: WorkspaceImportPreview
    var drafts = 0
    let finish: (Bool) -> Void

    private var counts: String {
        var items = [String]()
        func add(_ count: Int, _ label: String) {
            guard count > 0 else { return }
            items.append("\(count) \(label)" + (count == 1 ? "" : "s"))
        }
        add(preview.collections, "collection")
        add(preview.requests, "request")
        add(preview.environments, "environment")
        add(preview.profiles, "auth profile")
        add(preview.tlsProfiles, "TLS profile")
        add(preview.secretDescriptors, "secret descriptor")
        return items.isEmpty ? "Workspace details only" : items.joined(separator: "  ·  ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            RillToolHeading(
                title: "Import \(format)", subtitle: destination, icon: "square.and.arrow.down",
                guide: .importReview
            ).lineLimit(2).help(destination)
            Text(counts).font(.headline.monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
                .rillControlProbe("import.counts")
            if drafts > 0 {
                Text(
                    drafts == 1
                        ? "One imported draft will be saved as a request."
                        : "\(drafts) imported drafts will be saved as requests."
                ).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: RillSpacing.section) {
                if !preview.requestNames.isEmpty {
                    requests.frame(width: 264)
                    Divider()
                }
                notes
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            RillToolFooter {
                Spacer()
                Button("Apply Import") { finish(true) }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .rillControlProbe("import.apply")
                Button("Cancel") { finish(false) }.keyboardShortcut(.cancelAction)
                    .rillControlProbe("import.cancel")
            }
        }
        .rillDialogFrame(
            preview.requestNames.isEmpty ? .form : .review, scrolling: true,
            onClose: { finish(false) })
    }

    private var requests: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Requests", systemImage: "list.bullet").font(.headline)
                    .accessibilityAddTraits(.isHeader)
                if preview.requestNames.count < preview.requests {
                    Text("First \(preview.requestNames.count) of \(preview.requests)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            RillScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(preview.requestNames.indices, id: \.self) { index in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary)
                                .frame(width: 20, alignment: .trailing)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: preview.requestNames[index])
                                    .fixedSize(horizontal: false, vertical: true)
                                if preview.requestFindings.indices.contains(index),
                                    !preview.requestFindings[index].isEmpty
                                {
                                    Text(
                                        preview.requestFindings[index].map(\.rawValue).joined(
                                            separator: " · ")
                                    )
                                    .font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    ForEach(preview.requestFindings[index], id: \.rawValue) {
                                        finding in
                                        if let repair = finding.repair {
                                            Text(repair).font(.callout).fixedSize(
                                                horizontal: false, vertical: true)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .textSelection(.enabled).padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }.rillToolPanel().rillControlProbe("import.requests")
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Before you import", systemImage: "info.circle").font(.headline)
                .accessibilityAddTraits(.isHeader)
            RillScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if preview.warnings.isEmpty {
                        Text(
                            "No import warnings. Review the destination and item counts before applying."
                        )
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(preview.warnings.indices, id: \.self) { index in
                        Text(verbatim: preview.warnings[index]).lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                        if index + 1 < preview.warnings.count { Divider() }
                    }
                }
                .textSelection(.enabled).padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }.rillToolPanel().rillControlProbe("import.notes")
        }
    }
}
