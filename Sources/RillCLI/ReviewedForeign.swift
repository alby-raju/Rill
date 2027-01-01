import Foundation
import RillCore

extension Arguments {
    var foreignReview: Bool {
        command == "run" && ["insomnia", "httpie"].contains(value("format") ?? "")
    }

    /// Read-only conversion. Lossy imports require the separate preview/Apply flow.
    /// Discard the rest of the foreign workspace, including inherited credentials.
    func foreignSelection(file: URL, data: Data, id: String) throws -> ReviewedSelection {
        guard foreignReview, supportsPlanCheck, let name = value("request"),
            let format = value("format")
        else { throw ReviewError.input }
        let imported =
            try format == "insomnia"
            ? InsomniaImporter.parse(data) : HTTPieDesktopImporter.parse(data)
        let matches = imported.workspace.requests.filter { $0.name.utf8.elementsEqual(name.utf8) }
        guard flags.contains("accept-import-warnings"), imported.drafts.isEmpty,
            imported.secretValues.isEmpty, matches.count == 1,
            var draft = matches.first, draft.auth == .none, draft.tlsProfileID == nil,
            draft.authProfileID == nil, draft.credential.isEmpty,
            (draft.foreignScripts ?? []).isEmpty, AgentCapabilityCatalog.supportsReview(draft)
        else { throw ReviewError.unsupported }
        draft.collectionID = nil
        var workspace = Workspace()
        workspace.requests = [draft]
        var config = RunConfiguration()
        config.executionLimit = 1
        let native = try ReviewedNativeRun(
            workspace: workspace, requests: [draft], environment: nil, collection: nil,
            configuration: config, temporary: true)
        return try ReviewedSelection(
            native: native, file: file, snapshot: data, planID: id, command: "run-" + format,
            changes: [
                "Read-only " + format
                    + " conversion. \(imported.warnings.count) import notices. Original tests, scripts and transport settings do not run."
            ], showOrigins: flags.contains("show-origins"))
    }
}
