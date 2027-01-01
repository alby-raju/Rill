import Foundation
import RillCore

/// The preview, confirmation and dispatch consume the same bounded inputs.
/// Retain paths only to detect replacement. Never put them in a review or result.
struct ReviewedFiles: Sendable {
    private struct File: Sendable {
        let url: URL
        let limit: Int
        let data: Data

        init(_ path: String, limit: Int) throws {
            url = URL(fileURLWithPath: path)
            self.limit = limit
            data = try BoundedFileInput.read(url, limit: limit)
        }

        func check() throws {
            try Task.checkCancellation()
            guard (try? BoundedFileInput.read(url, limit: limit)) == data else {
                throw ReviewError.changed
            }
        }
    }

    private var variables: File?
    private var iterations: File?
    private var trust: File?
    var environment: Data? { variables?.data }
    var rows: Data? { iterations?.data }
    var ca: Data? { trust?.data }
    private(set) var iterationData: IterationData?
    private(set) var tls: FileTLSConfiguration?
    private(set) var chooseAttachment = false
    var count: Int { iterationData?.rows.count ?? 1 }

    init() {}
    init(_ args: Arguments) throws {
        guard args.command == "run", args.supportsPlanCheck else { return }
        chooseAttachment = args.flags.contains("choose-attachment")
        if let path = args.value("environment-file") {
            variables = try File(path, limit: ResourceLimits.workspaceBytes)
        }
        if let path = args.value("iteration-data") {
            let file = try File(path, limit: IterationData.maximumBytes)
            iterations = file
            let name = args.value("iteration-data-format") ?? file.url.pathExtension.lowercased()
            guard let format = IterationData.Format(rawValue: name) else { throw ReviewError.input }
            iterationData = try IterationData(data: file.data, format: format)
        }
        if let path = args.value("ca-cert") {
            let file = try File(path, limit: 1024 * 1024)
            trust = file
            tls = try FileTLSConfiguration(
                caCertificates: file.data, insecure: false, includeSystemRoots: false)
        }
    }
    func check() throws {
        try variables?.check()
        try iterations?.check()
        try trust?.check()
    }
    func details(_ origins: [String?]) throws -> [String] {
        var lines: [String] = []
        if environment != nil { lines.append("Use the reviewed environment file.") }
        if rows != nil { lines.append("Run \(count) reviewed data rows.") }
        if ca != nil {
            guard let first = origins.first ?? nil, first.hasPrefix("https://"),
                origins.allSatisfy({ $0 == first })
            else { throw ReviewError.unsupported }
            lines.append("Trust only the reviewed CA for this HTTPS origin.")
        }
        return lines
    }
}
