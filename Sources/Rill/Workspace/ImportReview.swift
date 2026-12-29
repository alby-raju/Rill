import RillCore
import SwiftUI

struct DefinitionReview: View {
    let plan: APIImportPlan
    let refreshing: Bool
    let finish: (NSApplication.ModalResponse) -> Void

    var body: some View {
        let counts = Dictionary(grouping: plan.changes, by: \.state).map {
            "\($0.key.rawValue) · \($0.value.count)"
        }.sorted().joined(separator: "   ")
        let uses = Dictionary(uniqueKeysWithValues: plan.review.map { ($0.key, $0) })
        let visible = plan.changes.prefix(300).map { change in
            let title = "\(change.state.rawValue) · \(String(change.key.prefix(300)))"
            guard let item = uses[change.key], item.linkedRequestID != nil || !item.mocks.isEmpty
            else { return title }
            let contract = item.contractEnabled ? " · contract enabled" : ""
            let mocks =
                item.definitionState == .removed && !item.mocks.isEmpty
                ? " · \(item.mocks.count) mock routes lose their operation"
                : " · \(item.mocks.count) linked mock routes"
            return title + "\n    \(item.enabledChecks) checks · \(item.captureIDs.count) captures"
                + contract + mocks
        }
        let changes =
            visible
            + (visible.count < plan.changes.count ? ["Showing the first 300 operations."] : [])
        let warnings = plan.warnings.prefix(30).map { String($0.prefix(500)) }
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            RillToolHeading(
                title: refreshing ? "Review definition refresh" : "Import API definition",
                subtitle: counts, icon: "square.and.arrow.down")
            Text(
                "Rill keeps your local edits and unlinks edited requests removed from the definition. Source snapshots and examples remain in plain text."
            )
            .fixedSize(horizontal: false, vertical: true)
            RillScrollView {
                Text(verbatim: (warnings + changes).joined(separator: "\n"))
                    .lineSpacing(3).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(RillSpacing.section)
            }.rillToolPanel()
            RillToolFooter {
                Spacer()
                Button("Cancel") { finish(.cancel) }.keyboardShortcut(.cancelAction)
                Button("Apply") { finish(.OK) }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
            }
        }
        .rillDialogFrame(.review, scrolling: true)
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
                title: "Import \(format)", subtitle: destination, icon: "square.and.arrow.down"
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
                Button("Cancel") { finish(false) }.keyboardShortcut(.cancelAction)
                    .rillControlProbe("import.cancel")
                Button("Apply Import") { finish(true) }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .rillControlProbe("import.apply")
            }
        }
        .rillDialogFrame(preview.requestNames.isEmpty ? .form : .review, scrolling: true)
    }

    private var requests: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Requests").font(.headline).accessibilityAddTraits(.isHeader)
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
                                Text(
                                    preview.requestFindings[index].map(\.rawValue).joined(
                                        separator: " · ")
                                )
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(.trailing, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }.rillControlProbe("import.requests")
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Before you import").font(.headline).accessibilityAddTraits(.isHeader)
            RillScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(preview.warnings.indices, id: \.self) { index in
                        Text(verbatim: preview.warnings[index]).lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                        if index + 1 < preview.warnings.count { Divider() }
                    }
                }
                .padding(.trailing, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }.rillControlProbe("import.notes")
        }
    }
}
