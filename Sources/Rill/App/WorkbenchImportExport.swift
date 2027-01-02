import RillCore
import SwiftUI
import UniformTypeIdentifiers

extension WorkbenchStore {
    func exportWorkspace() {
        guard canEdit else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Rill-workspace.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var snapshot = workspace
        snapshot.history = []
        WorkspaceOperations.excludeMaskedValues(from: &snapshot)
        for index in snapshot.requests.indices { snapshot.requests[index].credential = "" }
        let exported = snapshot
        Task {
            do { try await Task.detached { try WorkspaceFile.save(exported, to: url) }.value } catch
            { self.error = error.localizedDescription }
        }
    }
    func importWorkspace() {
        guard canEdit, persistenceAvailable else { return }
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importing = true
        cancel()
        Task {
            defer { importing = false }
            do {
                guard await saveWorkspaceNow() else { return }
                let current = workspace
                let plan = try await Task.detached {
                    try WorkspaceImportPlan(
                        incoming: WorkspaceFile.load(from: url), current: current)
                }.value
                let approved = await presentImportSheet(in: window) { finish in
                    ImportReview(
                        format: "Rill workspace",
                        destination: localSpaces?.title ?? workspace.name ?? "Default workspace",
                        preview: plan.preview, finish: finish)
                }
                guard approved else { return }
                invalidateTransferReviews()
                let merged = try await persistence.applyImport(plan, current: workspace)
                acceptImport(merged)

            } catch {
                self.error =
                    "Import failed without applying incoming changes. \(error.localizedDescription)"
                if (error as? WorkspaceError) == .conflict {
                    reportImportConflict(error)
                }
            }
        }
    }
    func exportInterchange(_ target: String) {
        guard canEdit else { return }
        Task { await reviewExport(target) }
    }

    private func reviewExport(_ target: String) async {
        let revision = syncGeneration
        let selectedID = selection
        let choice = await chooseRillAction(
            "Export " + target + "?",
            detail:
                "URLs, bodies, file paths and unmarked variables may contain secrets. Postman and Insomnia export current requests; Insomnia includes the selected environment. Foreign scripts are omitted to avoid enabling them in another app; Bruno exports a ZIP bundle with plain environments and omits scripts; form/file-body exports fail explicitly. Native secret references need local configuration. HAR exports the current request without sending it, with an explicitly unexecuted response placeholder. Masked HAR also redacts query values and nonessential headers. File references are exported as metadata only; unsupported profiles or bodies fail before writing.",
            icon: "square.and.arrow.up", first: "Export Masked",
            second: "Include Auth and Resolved Masked Values")
        guard choice != .cancel, canEdit, revision == syncGeneration, selection == selectedID else {
            return
        }
        let include = choice == .second
        let panel = NSSavePanel()
        panel.nameFieldStringValue =
            "Rill-" + target
            + (target == "HAR"
                ? ".har"
                : (target == "Insomnia collection"
                    ? ".yaml" : (target == "Bruno bundle" ? ".zip" : ".json")))
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let snapshot = workspace
        let request = selected
        let environment = environment
        let resolver = exportResolver(for: snapshot)
        Task {
            do {
                try await Task.detached {
                    let data: Data
                    switch target {
                    case "Bruno bundle":
                        data = try BrunoExporter.bundle(snapshot, includeCredentials: include)
                    case "Insomnia collection":
                        data = try InsomniaExporter.collection(
                            snapshot, environment: environment, includeCredentials: include)
                    case "Postman collection":
                        data = try PostmanExporter.collection(snapshot, includeCredentials: include)
                    case "Postman environment":
                        guard let environment else { throw ForeignExportError.unsupported }
                        data = try PostmanExporter.environment(environment)
                    default:
                        guard let request else { throw ForeignExportError.unsupported }
                        data = try HARExporter.request(
                            request, environment: environment, includeCredentials: include,
                            profiles: snapshot.authProfiles ?? [], secrets: resolver)
                    }
                    if target == "Bruno bundle" {
                        try BrunoExportFile.write(data, to: url)
                    } else if target == "Insomnia collection" {
                        try InsomniaExportFile.write(data, to: url)
                    } else {
                        try ForeignExportFile.write(data, to: url)
                    }
                }.value
            } catch { self.error = "Export did not complete. " + error.localizedDescription }
        }
    }
    func applyAPIDefinition(
        _ definition: APIDefinition, refreshing id: UUID?, singleRequest: Bool = false,
        access: APIImportAccess? = nil
    ) async -> Bool {
        guard canEdit, persistenceAvailable else { return false }
        importing = true
        cancel()
        defer { importing = false }
        guard await saveWorkspaceNow() else { return false }
        do {
            let current = workspace
            let review = Task.detached {
                try APIImportPlan(
                    definition, current: current, refreshing: id, access: access,
                    checkExamples: id == nil && !singleRequest)
            }
            let plan = try await withTaskCancellationHandler {
                try await review.value
            } onCancel: {
                review.cancel()
            }
            try Task.checkCancellation()
            let accepted = try plan.applying(to: current)
            let decision = await presentRillDialog { finish in
                if singleRequest, id == nil, definition.operations.count == 1,
                    let operation = definition.operations.first
                {
                    FirstRequestReview(
                        operation: operation, workspace: accepted,
                        accessSummary: plan.accessSummary, finish: finish)
                } else {
                    DefinitionReview(plan: plan, refreshing: id != nil, finish: finish)
                }
            }
            guard decision == .OK else { return false }
            try Task.checkCancellation()
            let updated = try await persistence.applyAPIPlan(plan, current: workspace)
            acceptImport(updated)
            let count = definition.operations.count
            let receipt =
                id == nil
                ? (count == 1 ? "Imported 1 request" : "Imported \(count) requests")
                : "Definition refreshed"
            apiImportStatus = receipt + " · " + plan.summary.reviewLabel
            return true
        } catch {
            if (error as? WorkspaceError) == .conflict {
                reportImportConflict(error)
            }
            self.error = error.localizedDescription
            return false
        }
    }
    func importForeign(_ format: ForeignImportFormat) {
        guard canEdit, persistenceAvailable, let window = NSApp.keyWindow ?? NSApp.mainWindow else {
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = format == .bruno
        panel.allowedContentTypes =
            format == .bruno
            ? [UTType(filenameExtension: "bru") ?? .plainText, .zip, .json]
            : (format == .insomnia
                ? [.json, .yaml, .zip] : format == .postman ? [.json, .zip] : [.json])
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importForeign(format, in: window, file: url)
    }
    func pasteForeign(_ format: ForeignImportFormat) {
        guard canEdit, persistenceAvailable, let window = NSApp.keyWindow ?? NSApp.mainWindow else {
            return
        }
        guard let text = NSPasteboard.general.string(forType: .string),
            text.utf8.count <= ResourceLimits.workspaceBytes
        else {
            error = "Paste a text document up to 32 MiB."
            return
        }
        importForeign(format, in: window, data: Data(text.utf8))
    }
    private func importForeign(
        _ format: ForeignImportFormat, in window: NSWindow, file: URL? = nil, data: Data? = nil
    ) {
        importing = true
        cancel()
        Task {
            defer { importing = false }
            do {
                guard await saveWorkspaceNow() else { return }
                let incoming: ForeignWorkspaceImport
                if format == .httpieDesktop {
                    let document = try await Task.detached {
                        if let file { return try HTTPieDesktopDocument(url: file) }
                        return try HTTPieDesktopDocument(data: data ?? Data())
                    }
                    .value
                    guard let (selected, restore) = try await selectHTTPie(document, in: window)
                    else {
                        return
                    }
                    incoming = try await Task.detached {
                        try document.imported(selected, restoreEditingData: restore)
                    }.value
                } else if let file, format != .bruno, file.pathExtension.lowercased() == "zip" {
                    let dump = try await Task.detached {
                        try ForeignDump(url: file, format: format)
                    }.value
                    guard let selected = await selectDump(dump, in: window) else { return }
                    incoming = try await Task.detached {
                        try dump.imported(selected)
                    }.value
                } else if let data {
                    incoming = try await Task.detached {
                        try format == .postman
                            ? PostmanImporter.parse(data) : InsomniaImporter.parse(data)
                    }.value
                } else if let url = file {
                    incoming = try await Task.detached {
                        try format.load(from: url)
                    }.value
                } else {
                    throw WorkspaceError.invalidStructure
                }
                guard
                    let destination = await chooseDestination(
                        incoming, in: window,
                        canCreate: localSpaces != nil && allowsLocalSpaces && !running
                    )
                else { return }
                let baseline = destination.baseline(workspace)
                let plan = try await Task.detached {
                    // After explicit review, import the selected tabs in the same atomic
                    // workspace transaction as the rest of the requests.
                    var proposed = incoming
                    proposed.workspace.requests.append(contentsOf: proposed.drafts)
                    proposed.drafts.removeAll()
                    return try ForeignImportPlan(
                        proposed, current: baseline, metadata: destination.metadata)
                }.value
                let approved = await presentImportSheet(in: window) { finish in
                    ImportReview(
                        format: format.rawValue,
                        destination: destination.summary(
                            currentName: localSpaces?.title ?? workspace.name ?? "Default workspace"
                        ),
                        preview: plan.preview, drafts: incoming.drafts.count, finish: finish)
                }
                guard approved else { return }
                if let name = destination.create {
                    guard let localSpaces, await checkpoint() else { return }
                    try await localSpaces.applyImportInNewSpace(plan, name: name)
                    return
                }
                invalidateTransferReviews()
                let updated = try await persistence.applyForeignImport(plan, current: workspace)
                acceptImport(updated)
                if destination.metadata.contains(.name) {
                    localSpaces?.refreshImportedName(workspace.name)
                }

            } catch {
                self.error = "Foreign import did not complete. \(error.localizedDescription)"
                if (error as? WorkspaceError) == .conflict {
                    reportImportConflict(error)
                }
            }
        }
    }
    func importCommand(_ result: CommandImport) async -> Bool {
        guard canEdit, persistenceAvailable else { return false }
        importing = true
        cancel()
        defer { importing = false }
        guard await saveWorkspaceNow() else { return false }
        do {
            var request = result.request
            request.collectionID = focusedCollectionID ?? workspace.collections.first?.id
            request.inheritsCollectionAuth = false
            let imported = try await persistence.importRequest(request, current: workspace)
            acceptImport(imported.workspace)

            selection = imported.requestID
            return true
        } catch {
            self.error = "Request import did not complete. \(error.localizedDescription)"
            if (error as? WorkspaceError) == .conflict {
                reportImportConflict(error)
            }
            return false
        }
    }
}
