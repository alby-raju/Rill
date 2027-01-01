import Foundation

/// Snapshot only the selected results. The picker stays on the main actor,
/// while encoding, staging and atomic publication inherit task cancellation.
package struct RunnerExport: Sendable {
    let report: RunReport?
    let matrix: MatrixReport?
    let load: LoadReport?
    let reproduction: RunReproduction?

    package init(
        report: RunReport?, matrix: MatrixReport?, load: LoadReport?, reproduction: RunReproduction?
    ) {
        self.report = report
        self.matrix = matrix
        self.load = load
        self.reproduction = reproduction
    }

    @concurrent package func files(_ format: RunReportFormat?) async throws -> [String: Data] {
        try Task.checkCancellation()
        var remaining = 32 * 1024 * 1024
        guard let format else {
            guard let load else { throw WorkflowError.invalidConfiguration }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(load)
            guard data.count <= remaining else { throw WorkflowError.limit }
            return ["rill-load.json": data]
        }
        let reports = report.map { [$0] } ?? matrix?.runs.map(\.report) ?? []
        var files: [String: Data] = [:]
        for (index, result) in reports.enumerated() {
            try Task.checkCancellation()
            var instructions = reproduction
            if report == nil, let matrix {
                instructions?.environmentID = matrix.runs[index].environmentID
            }
            for (name, data) in try RunReportExporter.files(
                result, format: format, reproduction: instructions)
            {
                guard data.count <= remaining else { throw WorkflowError.limit }
                remaining -= data.count
                files[reports.count == 1 ? name : "environment-\(index + 1)-" + name] = data
            }
        }
        guard !files.isEmpty else { throw WorkflowError.limit }
        return files
    }

    @concurrent package func write(_ files: [String: Data], to destination: URL) async throws {
        try Task.checkCancellation()
        if files.count == 1, let data = files.values.first {
            return try RunReportExporter.write(data, to: destination)
        }
        let stage = destination.appendingPathComponent(".rill-report-" + UUID().uuidString)
        try FileManager.default.createDirectory(
            at: stage, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: stage) }
        for (name, data) in files {
            try Task.checkCancellation()
            guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else {
                throw WorkflowError.invalidConfiguration
            }
            try RunReportExporter.write(data, to: stage.appendingPathComponent(name))
        }
        try Task.checkCancellation()
        try FileManager.default.moveItem(
            at: stage, to: destination.appendingPathComponent("Rill-report-" + UUID().uuidString))
    }
}
