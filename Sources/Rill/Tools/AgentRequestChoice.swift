import RillCore
import RillIntelligence
import SwiftUI

struct AgentRunConfiguration {
    let name: String
    let environment: String
    let summary: AgentRequestSummary
    let changedServer: Bool

    init(
        _ draft: RequestDraft, workspace: Workspace, environment: RillCore.Environment?,
        origin: String, file: Bool = false, fileEnvironment: String? = nil
    ) {
        let group = file ? nil : workspace.collections.first { $0.id == draft.collectionID }
        let title = RunConsole.label(draft.name.isEmpty ? "Untitled request" : draft.name)
        name = group.map { RunConsole.label($0.name) + " / " + title } ?? title
        self.environment =
            file
            ? (fileEnvironment.map { RunConsole.label($0) } ?? "Attached file settings")
            : environment.map { RunConsole.label($0.name) } ?? "No environment"
        summary = AgentRequestSummary(draft, environment: environment, origin: origin)
        let original = AgentMessageInput.currentOrigin(draft, environment: environment)
        changedServer = original != nil && original != origin
    }
}

struct AgentRequestChoiceView: View {
    private typealias Target = AgentWorkspaceContext.Target
    @ViewState private var page = 0
    @ViewState private var filter = ""
    private let pageSize = 5
    let choice: AgentChat.RequestChoice
    let choose: (AgentWorkspaceContext.Target) -> Void
    let canEditMessage: Bool
    let edit: () -> Void
    @EnvironmentObject private var store: WorkbenchStore

    // Search only the targets already offered for this turn. Filtering never
    // submits chat text or includes an endpoint, body or header in the search.
    private var matches: [Target] {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return choice.matches }
        let groups = Set(
            store.workspace.collections.compactMap { group in
                group.name.localizedStandardContains(query) ? group.id : nil
            })
        var hits = Set(groups.map(Target.collection))
        for request in store.workspace.requests {
            if request.name.localizedStandardContains(query)
                || request.collectionID.map(groups.contains) == true
            {
                hits.insert(.request(request.id))
            }
        }
        return choice.matches.filter(hits.contains)
    }

    private var hint: String {
        switch choice.operation {
        case .edit: "Review the proposed change"
        case .run, .load: "Review the configuration before sending"
        case .explain: "Explain this selection"
        case .results: "Show results for this selection"
        }
    }

    var body: some View {
        let results = matches
        let pages = max(1, (results.count + pageSize - 1) / pageSize)
        let current = min(page, pages - 1)
        VStack(alignment: .leading, spacing: 9) {
            Label(choice.question, systemImage: "questionmark.bubble")
                .font(.headline).fixedSize(horizontal: false, vertical: true)
            if choice.matches.count > pageSize {
                TextField("Filter by request or collection name", text: $filter)
                    .textFieldStyle(RillTextFieldStyle(size: .compact))
                    .accessibilityLabel("Filter by request or collection name")
                    .onChange(of: filter) { _, _ in page = 0 }
            }
            if results.isEmpty {
                Text("No matches. Try a shorter name.").foregroundStyle(.secondary)
            }
            ForEach(results.dropFirst(current * pageSize).prefix(pageSize), id: \.self) { target in
                row(target)
            }
            HStack(spacing: 8) {
                Button(canEditMessage ? "Edit message" : "Cancel", action: edit)
                Spacer(minLength: 0)
                if pages > 1 {
                    Text("\(current + 1) of \(pages)").font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Page \(current + 1) of \(pages)")
                    Button("Previous") { page = current - 1 }.disabled(current == 0)
                    Button("Next") { page = current + 1 }.disabled(current + 1 == pages)
                }
            }.buttonStyle(RillButtonStyle(size: .compact))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func row(_ target: Target) -> some View {
        switch target {
        case .collection(let id):
            if let group = store.workspace.collections.first(where: { $0.id == id }) {
                let count = store.workspace.requests.count { $0.collectionID == id }
                let detail =
                    count == 1 ? "Collection · 1 request" : "Collection · \(count) requests"
                option(target, detail: detail) {
                    Image(systemName: "folder").foregroundStyle(RillPalette.accent)
                    Text(verbatim: RunConsole.label(group.name)).fontWeight(.semibold)
                }
            }
        case .request(let id):
            if let request = store.editor.request(id, in: store.workspace) {
                let group = store.workspace.collections.first { $0.id == request.collectionID }
                let summary = AgentRequestSummary(request, environment: store.environment)
                let detail = String(summary.endpoint.dropFirst(request.method.rawValue.count + 1))
                option(target, detail: detail) {
                    Text(verbatim: request.method.rawValue)
                        .font(.caption.monospaced().bold()).foregroundStyle(
                            methodColor(request.method))
                    Text(verbatim: RunConsole.label(request.name)).fontWeight(.semibold)
                    Spacer(minLength: 0)
                    Text(verbatim: RunConsole.label(group?.name ?? "Unfiled"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func option<Title: View>(
        _ target: Target, detail: String, @ViewBuilder title: () -> Title
    ) -> some View {
        Button {
            choose(target)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) { title() }
                    Text(verbatim: detail).font(.callout).foregroundStyle(.secondary)
                }
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").foregroundStyle(RillPalette.accent)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(RillPalette.info.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
            .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle(radius: 11))
        .accessibilityHint(hint)
        .help(detail)
    }
}
