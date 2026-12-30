import RillCore
import SwiftUI

struct RequestTransfer: Identifiable {
    let id = UUID()
    let requestIDs: [UUID]
    let copy: Bool
}

struct RequestTransferSheet: View {
    @EnvironmentObject var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    let transfer: RequestTransfer
    var didTransfer: (UUID?) -> Void = { _ in }
    @ViewState private var destination: UUID?
    @ViewState<Bool> private var destinationChosen = false
    @ViewState private var search = ""
    @ViewState private var creating = false
    @ViewState private var name = ""
    @FocusState private var naming: Bool
    @ViewState private var failure: String?
    private var requests: [RequestDraft] {
        (try? store.editor.requests(transfer.requestIDs, in: store.workspace)) ?? []
    }
    var body: some View {
        let requests = requests
        let source = requests.first?.collectionID
        let sameCollection = !requests.isEmpty && requests.allSatisfy { $0.collectionID == source }
        let matches = store.workspace.collections.filter {
            search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
        }
        let ready =
            store.canEdit && !requests.isEmpty && requests.count == transfer.requestIDs.count
            && (creating
                ? !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                : destinationChosen && (transfer.copy || !sameCollection || destination != source))
        VStack(alignment: .leading, spacing: 16) {
            RillToolHeading(
                title: transfer.copy ? "Copy to collection" : "Move to collection",
                subtitle: requests.count == 1
                    ? RunConsole.label(requests[0].name) : "\(requests.count) requests selected",
                icon: transfer.copy ? "doc.on.doc" : "folder", guide: .collection
            ).lineLimit(2)
            HStack {
                if creating {
                    TextField("New collection name", text: $name)
                        .focused($naming).onAppear { naming = true }
                        .accessibilityLabel("New collection name")
                } else {
                    RillSearchField("Find a collection", text: $search)
                }
                Button(
                    creating ? "Use existing" : "New collection",
                    systemImage: creating ? "folder" : "folder.badge.plus"
                ) {
                    failure = nil
                    if name.isEmpty { name = search }
                    creating.toggle()
                }
                .rillControlProbe("transfer.new")
            }
            .textFieldStyle(RillTextFieldStyle())
            RillScrollView {
                LazyVStack(spacing: 4) {
                    SelectionRow(
                        title: "Unfiled", detail: "Keep outside collections", icon: "tray",
                        selected: !creating && destinationChosen && destination == nil
                    ) { choose(nil) }
                    ForEach(matches) { collection in
                        SelectionRow(
                            title: collection.name,
                            detail: sameCollection && collection.id == source
                                ? "Current collection" : "",
                            selected: !creating && destinationChosen && destination == collection.id
                        ) { choose(collection.id) }
                    }
                    if matches.isEmpty && !search.isEmpty {
                        Text("No matching collections").foregroundStyle(.secondary)
                            .padding(RillSpacing.section)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(creating ? "Create a new collection" : destinationTitle)
                .font(.caption.weight(.semibold)).lineLimit(2)
            Text(
                transfer.copy
                    ? "Copies each request with its current settings."
                    : "Keeps each request’s ID and history."
            )
            .font(.caption).foregroundStyle(.secondary)
            if let failure { Text(failure).font(.caption).foregroundStyle(.red) }
            ImpactPreview(
                change: ready
                    ? .transfer(transfer.requestIDs, to: destination, creating: creating) : nil,
                summaryHeight: 92
            ) { reviewed in
                RillToolFooter {
                    Spacer()
                    Button(actionTitle) {
                        do {
                            if creating {
                                try store.transferRequests(
                                    transfer.requestIDs, toNewCollection: name, copy: transfer.copy)
                            } else {
                                try store.transferRequests(
                                    transfer.requestIDs, to: destination, copy: transfer.copy)
                            }
                            didTransfer(store.focusedCollectionID)
                            dismiss()
                        } catch { failure = error.localizedDescription }
                    }.buttonStyle(RillButtonStyle(emphasis: .primary)).keyboardShortcut(
                        .defaultAction
                    )
                    .disabled(!ready || !reviewed)
                    #if DEBUG
                        .background {
                            if RillPreview.checkingControls {
                                ControlProbe(name: "transfer.apply", selected: ready && reviewed)
                            }
                        }
                    #endif
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
        }.rillDialogFrame(.review, scrolling: true)
            .onAppear {
                if sameCollection { choose(source) }
            }
    }

    private var actionTitle: String {
        if creating { return transfer.copy ? "Create and Copy" : "Create and Move" }
        let noun = transfer.requestIDs.count == 1 ? "Request" : "Requests"
        return transfer.copy ? "Copy \(noun)" : "Move \(noun)"
    }

    private var destinationTitle: String {
        guard destinationChosen else { return "Choose a destination" }
        let title = store.workspace.collections.first { $0.id == destination }?.name ?? "Unfiled"
        return "Destination: " + title
    }

    private func choose(_ id: UUID?) {
        creating = false
        failure = nil
        destination = id
        destinationChosen = true
    }
}
