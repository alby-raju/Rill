import Foundation
import RillCore

/// Handles one response, including redirects, output selection and verified resume.
final class TerminalResponse {
    private let options: TerminalOptions
    private let request: TerminalRequest
    private let limit: Int
    private var display: TerminalDisplay
    private(set) var status = 0
    private var statusLine = ""
    private(set) var headers: [Field] = []
    private var body = Data()
    var uploaded = Data()
    private var sent: [(String, [Field])] = []
    private var wireBytes = 0

    // Only parse outgoing header blocks. Ignore TLS debug records, proxy tunnels
    // and credentials supplied invisibly by netrc or a proxy.
    func capture(_ bytes: Data) {
        wireBytes += bytes.count
        guard wireBytes <= 1024 * 1024, sent.count < 32 else { return }
        let lines = String(decoding: bytes, as: UTF8.self).components(separatedBy: "\r\n")
        guard let first = lines.first, first.hasPrefix(request.method + " ") else { return }
        var fields: [Field] = []
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = String(line[..<colon])
            let key = name.lowercased()
            if key.hasPrefix("proxy-") { continue }
            if key == "authorization" && request.header(name) == nil && !options.has("auth") {
                continue
            }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            fields.append(Field(name: name, value: value))
        }
        sent.append((first, fields))
    }
    private var headerBytes = 0
    private(set) var received = 0
    private(set) var stoppedEarly = false
    private var streaming = false
    private(set) var redirect: URL?
    private var intermediate: [(String, [Field])] = []
    private var sink: ResponseFileSink?
    private let comparing: ResponseFileSink?
    private var prefix = 0
    private var progress = DownloadProgress()
    private var selection: String {
        redirect == nil ? options.selection : options.historySelection
    }
    private func header(_ key: String) -> String? {
        headers.first { $0.name.lowercased() == key.lowercased() }?.value
    }

    init(
        _ options: TerminalOptions, request: TerminalRequest, display: TerminalDisplay,
        sink: ResponseFileSink?, comparing: ResponseFileSink?
    ) throws {
        self.options = options
        self.request = request
        self.display = display
        self.sink = sink
        self.comparing = comparing
        limit = try options.integer("max-headers", default: 100, range: 1...10000)
    }

    func acceptHeader(_ bytes: Data) throws {
        try Task.checkCancellation()
        headerBytes += bytes.count
        guard headerBytes <= 1024 * 1024 else { throw RillError.responseTooLarge }
        let line = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .newlines)
        if line.hasPrefix("HTTP/") {
            if status != 0 {
                guard intermediate.count < 32 else { throw RillError.responseTooLarge }
                intermediate.append((statusLine, headers))
                headers = []
                body = Data()
                received = 0
            }
            guard let number = line.split(separator: " ").dropFirst().first.flatMap({ Int($0) }),
                (100...599).contains(number)
            else { throw CLIError.runtime }
            status = number
            statusLine = line
        } else if line.isEmpty && status >= 200 && status != 401 && status != 407 && received == 0
            && !options.has("download") && !options.has("output")
            && !options.selection.contains("b")
            && !(options.historySelection.contains("b") && options.has("follow")
                && [301, 302, 303, 307, 308].contains(status) && header("Location") != nil)
        {
            // A headers-only exchange should not wait for a slow or infinite body.
            try beginBody()
            stoppedEarly = true
        } else if let index = line.firstIndex(of: ":") {
            let name = String(line[..<index])
            guard HTTPEncoding.isHeaderName(name), headers.count < limit else {
                throw CLIError.runtime
            }
            let value = line[line.index(after: index)...].trimmingCharacters(in: .whitespaces)
            headers.append(Field(name: name, value: value))
        }
    }

    private func beginBody() throws {
        if options.has("follow") && [301, 302, 303, 307, 308].contains(status),
            let location = header("Location")
        {
            guard let target = URL(string: location, relativeTo: request.url)?.absoluteURL,
                target.user == nil, target.password == nil,
                ["http", "https"].contains(target.scheme?.lowercased())
            else { throw CLIError.runtime }
            redirect = target
        }
        let history = options.historySelection
        var sentIndex = 0
        for (line, fields) in intermediate {
            if history.contains("H"), sentIndex + 1 < sent.count {
                try display.headers(sent[sentIndex].0, fields: sent[sentIndex].1)
                sentIndex += 1
            }
            if history.contains("h") { try display.headers(line, fields: fields) }
        }
        if selection.contains("H") {
            if let (line, fields) = sent.last {
                try display.headers(line, fields: fields)
            } else {
                try display.headers(request.startLine, fields: request.fields)
            }
        }
        if selection.contains("B") && request.body.exists {
            try display.body(
                request.body.streaming ? uploaded : request.body.data,
                mime: request.header("Content-Type"), response: false)
        }
        if selection.contains("h") { try display.headers(statusLine, fields: headers) }
        let isDownload = options.has("download")
        if redirect == nil && (options.has("output") || isDownload)
            && (!isDownload || (200...299).contains(status))
        {
            if sink == nil && (options.has("output") || options.terminal) {
                let name = options.value("output") ?? downloadName()
                guard !name.isEmpty else { throw CLIError.usage("Use a nonempty output path.") }
                let destination = URL(fileURLWithPath: name).standardizedFileURL
                let inputs = [
                    "cert", "cert-key", "netrc-file", "session", "session-read-only",
                    "session-key-file", "verify", "proxy-ca-cert",
                ]
                for key in inputs {
                    if let path = options.value(key),
                        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
                            == destination.resolvingSymlinksInPath()
                    {
                        throw CLIError.usage("Output conflicts with an input file.")
                    }
                }
                sink = try ResponseFileSink(
                    destination: destination, overwrite: options.has("overwrite"), resumeETag: nil)
            }
            if let sink {
                var combined: [String: String] = [:]
                for field in headers {
                    let key = field.name.lowercased()
                    if combined[key] != nil
                        && ["etag", "content-range", "content-encoding"].contains(key)
                    {
                        throw ResponseDownloadError.invalidResumeResponse
                    }
                    combined[key] = field.value
                }
                guard
                    let response = HTTPURLResponse(
                        url: request.url, statusCode: status, httpVersion: nil,
                        headerFields: combined)
                else { throw CLIError.runtime }
                prefix = try sink.prepareResponse(response, limit: 256 * 1024 * 1024)
            }
        }
        streaming =
            !isDownload && sink == nil && selection.contains("b")
            && (options.has("stream")
                || header("Content-Type")?.lowercased().hasPrefix("text/event-stream") == true)
    }

    private func downloadName() -> String {
        var candidate = request.url.lastPathComponent
        if let disposition = header("Content-Disposition") {
            for part in disposition.components(separatedBy: ";") {
                let fragment = part.trimmingCharacters(in: .whitespaces)
                if fragment.lowercased().hasPrefix("filename=") {
                    candidate = String(fragment.dropFirst(9)).trimmingCharacters(
                        in: CharacterSet(charactersIn: "\""))
                }
            }
        }
        let legal = candidate.unicodeScalars.allSatisfy {
            $0.value >= 32 && $0.value != 127 && $0 != "/" && $0 != "\\" && $0 != ":"
        }
        if candidate.isEmpty || !legal || candidate.hasPrefix(".") || candidate.utf8.count > 220 {
            candidate = "download"
        }
        var name = candidate
        for index in 1...1000 {
            if !FileManager.default.fileExists(atPath: name) { break }
            name = candidate + "-" + String(index)
        }
        return name
    }

    func accept(_ chunk: Data) throws -> Bool {
        try Task.checkCancellation()
        if let comparing {
            guard status == 206, received + chunk.count <= comparing.prefixSize else {
                throw ResponseDownloadError.invalidResumeResponse
            }
            try comparing.comparePrefix(chunk)
            received += chunk.count
            return true
        }
        if received == 0 { try beginBody() }
        if redirect != nil && !selection.contains("b") {
            stoppedEarly = true
            return false
        }
        let saving = options.has("download") && redirect == nil
        if !saving && sink == nil && !selection.contains("b") {
            stoppedEarly = true
            return false
        }
        let maxBytes = saving || streaming ? 256 * 1024 * 1024 : 16 * 1024 * 1024
        guard prefix + received + chunk.count <= maxBytes else { throw RillError.responseTooLarge }
        received += chunk.count
        if redirect == nil, let sink, !saving || (200...299).contains(status) {
            try sink.write(chunk)
        } else if saving {
            if (200...299).contains(status) && !options.terminal && !options.has("output") {
                try display.write(chunk)
            }
        } else if streaming {
            try display.stream(chunk, mime: header("Content-Type"))
        } else {
            body.append(chunk)
        }
        if saving && !options.quiet { try progress.record(received, prefix: prefix) }
        return true
    }

    func finish(elapsed: Double) throws {
        guard status != 0 else { throw CLIError.runtime }
        if let comparing {
            let expected = "bytes 0-\(comparing.prefixSize-1)/"
            guard status == 206, received == comparing.prefixSize,
                let range = header("Content-Range"), range.hasPrefix(expected),
                let total = Int(range.dropFirst(expected.count)), total > received,
                total <= 256 * 1024 * 1024,
                let tag = header("ETag"),
                headers.filter({ $0.name.lowercased() == "etag" }).count == 1,
                headers.filter({ $0.name.lowercased() == "content-range" }).count == 1
            else { throw ResponseDownloadError.invalidResumeResponse }
            try comparing.bindPrefix(etag: tag)
            return
        }
        if received == 0 && !stoppedEarly { try beginBody() }
        if redirect == nil, let sink, !options.has("download") || (200...299).contains(status) {
            try sink.validateCompletion(received: received)
            try sink.commit()
        } else if streaming {
            try display.stream(Data(), mime: header("Content-Type"), finish: true)
        } else if selection.contains("b") && !body.isEmpty {
            try display.body(body, mime: header("Content-Type"), response: true)
        }
        if options.has("download") && redirect == nil && !options.quiet {
            try progress.finish(status: status, bytes: prefix + received)
        }
        if selection.contains("m") {
            try display.text(
                String(
                    format: "\nElapsed: %.3f s\nStatus: %d\nSize: %d bytes\n", elapsed, status,
                    received))
        }
    }
}

private struct DownloadProgress {
    private var last = 0

    mutating func record(_ received: Int, prefix: Int) throws {
        guard last == 0 || received - last >= 256 * 1024 else { return }
        try FileHandle.standardError.write(
            contentsOf: Data("\rDownloaded \(prefix+received) bytes".utf8))
        last = received
    }

    func finish(status: Int, bytes: Int) throws {
        try FileHandle.standardError.write(
            contentsOf: Data("\rHTTP \(status) · \(bytes) bytes\n".utf8))
    }
}
