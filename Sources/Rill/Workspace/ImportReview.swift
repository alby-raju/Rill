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

struct FirstRequestReview: View {
    let operation: APIOperation
    let workspace: Workspace
    let accessSummary: [String]
    let finish: (NSApplication.ModalResponse) -> Void

    var body: some View {
        let request =
            workspace.requests.first { $0.id == operation.request.id } ?? operation.request
        let profile = workspace.authProfiles?.first { $0.id == request.authProfileID }
        let tls = workspace.tlsProfiles?.first { $0.id == request.tlsProfileID }
        let signIn = profile == nil && (operation.needsAuthentication || request.auth != .none)
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            RillDialogHeading(
                title: "Save one request?", detail: "Nothing is sent until you choose Send.",
                icon: "doc.text.magnifyingglass", guide: .api)
            RillScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: request.method.rawValue + " " + request.url)
                        .font(.body.monospaced()).textSelection(.enabled)
                    ForEach(accessSummary.indices, id: \.self) { Text(verbatim: accessSummary[$0]) }
                    if let profile { Label(profile.name, systemImage: "key.horizontal") }
                    if let tls { Label(tls.name, systemImage: "lock.shield") }
                    if ![HTTPMethod.GET, .HEAD, .OPTIONS].contains(request.method) {
                        Label(
                            "Sending this request could change data. Check that this is a test server.",
                            systemImage: "exclamationmark.triangle")
                    }
                    if signIn {
                        Text("Auth opens next. Enter the credentials provided by your team.")
                    }
                    Text(
                        "Review the request, choose Send, then open Checks to see whether the response matches the spec."
                    )
                    Divider()
                    Text(
                        "Rill saves this request and the full spec in your workspace. Examples and ordinary fields are plain text. Keep passwords and tokens in Auth."
                    )
                    ForEach(
                        Array(
                            operation.remainingGaps(signedIn: profile != nil).filter {
                                !$0.hasPrefix("Configure credentials for security scheme:")
                            }.enumerated()), id: \.offset
                    ) { gap in
                        Label(gap.element, systemImage: "exclamationmark.triangle")
                    }
                }.font(.callout).fixedSize(horizontal: false, vertical: true).padding(4)
            }
            RillToolFooter {
                Button(signIn ? "Save and open Auth" : "Save and open request") { finish(.OK) }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                Button("Back") { finish(.cancel) }.keyboardShortcut(.cancelAction)
            }
        }.rillDialogFrame(.form, onClose: { finish(.cancel) })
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
        case .locallyEdited, .skipped: .orange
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

    private func guidance(_ topic: APIImportReviewNotes.Topic) -> (
        title: String, hint: String, icon: String, term: String
    ) {
        switch topic {
        case .parameter:
            (
                "Parameter warnings",
                "You can import these requests. Review disabled fields before sending.",
                "exclamationmark.triangle", "OpenAPI"
            )
        case .example:
            (
                "Examples to review",
                "Open these requests to check the generated data against the spec before sending.",
                "exclamationmark.circle", "Offline example"
            )
        case .authentication:
            (
                "Sign-in needed", "Choose credentials in Auth before sending these requests.",
                "key", "Sign-in"
            )
        case .inputs:
            (
                "Sample values",
                "Replace generated IDs, parameters and bodies with your test data.", "text.cursor",
                "OpenAPI"
            )
        case .uploads:
            (
                "File uploads", "Choose local files in Body. Optional uploads start turned off.",
                "paperclip", "Request body"
            )
        case .status:
            (
                "Success code unspecified",
                "The spec gives no exact 2xx code. Set the expected status in Checks if you know it.",
                "checklist", "Expected response"
            )
        case .other:
            (
                "Manual setup", "Expand to see which settings need your attention before sending.",
                "slider.horizontal.3", "OpenAPI"
            )
        }
    }

    private func detail(_ text: String) -> String {
        let credential = "Configure credentials for security scheme: "
        if text.hasPrefix(credential) {
            return "Sign-in method · " + text.dropFirst(credential.count)
        }
        if text.hasPrefix("OAuth/OpenID") {
            return "Choose a saved profile or provide an access token."
        }
        let generated = "Review generated required "
        if text.hasPrefix(generated) {
            let field = String(text.dropFirst(generated.count))
            if field.hasPrefix("body parameter:") { return "Review the generated request body." }
            return "Replace the sample value for the " + field
        }
        return text
    }

    private func topicRow(
        _ topic: APIImportReviewNotes.Topic, entries: [APIImportReviewNotes.Entry]
    ) -> some View {
        let info = guidance(topic)
        return DisclosureGroup {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(entries.prefix(300), id: \.key) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: String(entry.key.prefix(300))).font(
                            .callout.monospaced().weight(.medium))
                        if topic != .status {
                            ForEach(entry.details.indices.prefix(8), id: \.self) { i in
                                Text(verbatim: String(detail(entry.details[i]).prefix(500))).font(
                                    .callout
                                )
                                .foregroundStyle(.secondary)
                            }
                            if entry.details.count > 8 {
                                Text("Showing the first 8 notes for this request.").font(.caption)
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                if entries.count > 300 { Text("Showing the first 300 matching requests.") }
            }.padding(.leading, 34).padding(.vertical, 8)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: info.icon).foregroundStyle(RillPalette.accent)
                    .frame(width: 26, height: 26)
                    .background(
                        RillPalette.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 3) {
                    Text(info.title).font(.headline).rillExplain(info.term)
                    Text(info.hint).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Text(entries.count == 1 ? "1 request" : "\(entries.count) requests")
                    .font(.caption.monospacedDigit().weight(.medium)).foregroundStyle(.secondary)
            }.padding(.vertical, 3)
        }.help("Show the affected requests and setup details")
    }

    @ViewBuilder private var setupNotes: some View {
        let notes = plan.notes
        if notes.checkedExamples > 0 {
            Label(
                "Checked \(notes.checkedExamples) of \(plan.changes.count) requests offline. No sign-in or live API calls.",
                systemImage: "checklist"
            )
            .font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .rillExplain("Offline example")
        }
        if !notes.newCollections.isEmpty {
            DisclosureGroup {
                ForEach(notes.newCollections.prefix(300), id: \.self) { name in
                    Text(verbatim: String(name.prefix(500))).frame(
                        maxWidth: .infinity, alignment: .leading)
                }
                if notes.newCollections.count > 300 { Text("Showing the first 300 collections.") }
            } label: {
                Label(
                    notes.newCollections.count == 1
                        ? "1 new collection" : "\(notes.newCollections.count) new collections",
                    systemImage: "folder.badge.plus"
                )
                .font(.headline).rillExplain("Collection")
            }.help("Show where these requests will be saved")
            if notes.renamedCollections {
                Text(
                    "A name is already in use. New collections get a number to keep access separate. To update existing requests, cancel and choose the saved definition instead."
                )
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
        }
        ForEach(notes.notices.indices.prefix(100), id: \.self) { i in
            Label(String(notes.notices[i].prefix(500)), systemImage: "info.circle")
                .fixedSize(horizontal: false, vertical: true)
        }
        if notes.notices.count > 100 { Text("Showing the first 100 notices.") }
        ForEach(APIImportReviewNotes.Topic.allCases, id: \.self) { topic in
            if let entries = notes.entries[topic] {
                topicRow(topic, entries: entries)
                Divider()
            }
        }
    }

    var body: some View {
        let counts = Dictionary(grouping: plan.changes, by: \.state).map {
            "\(description($0.key)) · \($0.value.count)"
        }.sorted().joined(separator: "   ")
        let uses = Dictionary(uniqueKeysWithValues: plan.review.map { ($0.key, $0) })
        let changes = plan.changes.prefix(300)
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            RillToolHeading(
                title: refreshing ? "Review definition refresh" : "Import API definition",
                subtitle: counts, icon: "square.and.arrow.down", guide: .api)
            if plan.summary.warnings + plan.summary.needsSetup + plan.summary.skipped > 0 {
                Text(plan.summary.reviewLabel).font(.callout).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 5) {
                if refreshing {
                    Text(
                        "Local edits are kept. Edited requests removed from the spec will be unlinked."
                    )
                } else {
                    Label(
                        "Ready to import. Finish setup before sending requests.",
                        systemImage: "checkmark.circle.fill"
                    )
                    .font(.headline).foregroundStyle(RillPalette.accent)
                }
                Text("The spec and examples are saved in plain text. Remove secrets before saving.")
                    .font(.callout).foregroundStyle(.secondary)
            }.fixedSize(horizontal: false, vertical: true)
            RillScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if !plan.accessSummary.isEmpty {
                        Label("Access for this import", systemImage: "lock.shield").font(.headline)
                        ForEach(plan.accessSummary.indices, id: \.self) {
                            Text(verbatim: plan.accessSummary[$0])
                        }
                        Divider()
                    }
                    setupNotes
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
        .rillDialogFrame(.review, onClose: { finish(.cancel) })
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
            preview.requestNames.isEmpty && preview.warnings.isEmpty ? .decision : .review,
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
