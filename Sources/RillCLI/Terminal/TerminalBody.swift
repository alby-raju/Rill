import Darwin
import Foundation
import RillCore
import RillTransfer
import UniformTypeIdentifiers

struct TerminalBody {
    var data = Data()
    var contentType: String?
    var streaming = false
    var deflated = false
    var exists: Bool { streaming || contentType != nil }

    struct Part {
        var name: String
        var value: Data
        var filename: String?
        var mime: String?
    }

    static func file(_ path: String) throws -> Data {
        guard !path.isEmpty else { throw CLIError.usage("Supply a regular input file.") }
        return try BoundedFileInput.read(URL(fileURLWithPath: path), limit: 32 * 1024 * 1024)
    }

    static func part(_ name: String, _ source: String) throws -> Part {
        var components: [String] = []
        var item = ""
        var escaped = false
        for character in source {
            if character == ";" && !escaped {
                components.append(TerminalRequest.unescape(item))
                item = ""
            } else {
                item.append(character)
            }
            escaped = !escaped && character == "\\"
        }
        components.append(TerminalRequest.unescape(item))
        let path = components[0]
        let url = URL(fileURLWithPath: path)
        let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
        var part = Part(
            name: name, value: try file(path), filename: url.lastPathComponent,
            mime: type ?? "application/octet-stream")
        for attribute in components.dropFirst() {
            if attribute.hasPrefix("type=") {
                part.mime = String(attribute.dropFirst(5))
            } else if attribute.hasPrefix("filename=") {
                part.filename = String(attribute.dropFirst(9))
            } else {
                throw CLIError.usage("Expected ;type= or ;filename= on a file item.")
            }
        }
        return part
    }

    static func quoted(_ string: String) throws -> String {
        guard !string.utf8.contains(where: { $0 < 32 || $0 == 127 }) else {
            throw UploadError.invalidPart
        }
        return string.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(
            of: "\"", with: "\\\"")
    }

    mutating func setForm(_ parts: [Part], options: TerminalOptions) throws {
        if !options.has("multipart") && !options.has("boundary")
            && !parts.contains(where: { $0.filename != nil })
        {
            contentType = "application/x-www-form-urlencoded"
            data = Data(
                parts.map {
                    HTTPEncoding.formComponent($0.name) + "="
                        + HTTPEncoding.formComponent(String(decoding: $0.value, as: UTF8.self))
                }.joined(separator: "&").utf8)
            return
        }
        let boundary = options.value("boundary") ?? ("Rill-" + UUID().uuidString)
        guard HTTPEncoding.isHeaderName(boundary), boundary.utf8.count <= 70 else {
            throw CLIError.usage("Invalid multipart boundary.")
        }
        contentType = "multipart/form-data; boundary=\(boundary)"
        let marker = Data(("--" + boundary).utf8)
        for part in parts {
            guard part.value.range(of: marker) == nil else {
                throw CLIError.usage("Boundary occurs inside the payload.")
            }
            var line =
                "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(try Self.quoted(part.name))\""
            if let filename = part.filename {
                line += "; filename=\"\(try Self.quoted(filename))\""
            }
            if let mime = part.mime { line += "\r\nContent-Type: \(try Self.quoted(mime))" }
            data.append(contentsOf: (line + "\r\n\r\n").utf8)
            data.append(part.value)
            data.append(contentsOf: "\r\n".utf8)
        }
        data.append(contentsOf: "--\(boundary)--\r\n".utf8)
    }

    mutating func compress(force: Bool) throws {
        var length = compressBound(UInt(data.count))
        var compressed = Data(count: Int(length))
        let result = compressed.withUnsafeMutableBytes { output in
            data.withUnsafeBytes { input in
                compress2(
                    output.bindMemory(to: UInt8.self).baseAddress, &length,
                    input.bindMemory(to: UInt8.self).baseAddress, UInt(input.count),
                    Z_DEFAULT_COMPRESSION)
            }
        }
        guard result == Z_OK else { throw CLIError.runtime }
        if force || length < data.count {
            data = compressed.prefix(Int(length))
            deflated = true
        }
    }

    static func stdin(_ options: TerminalOptions) async throws -> Data {
        let deadline = ContinuousClock.now.advanced(by: .seconds(options.timeout))
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        while true {
            try Task.checkCancellation()
            guard .now < deadline else { throw TerminalFailure.timeout }
            let ready = poll(&descriptor, 1, 0)
            if ready == 0 {
                try await Task.sleep(for: .milliseconds(10))
                continue
            }
            if ready < 0 && errno == EINTR { continue }
            guard ready > 0 else { throw CLIError.runtime }
            let count = Darwin.read(STDIN_FILENO, &buffer, buffer.count)
            if count == 0 { return result }
            if count < 0 && errno == EINTR { continue }
            guard count > 0, result.count + count <= 32 * 1024 * 1024 else {
                throw CLIError.usage("Buffered standard input exceeds 32 MiB.")
            }
            result.append(contentsOf: buffer.prefix(count))
        }
    }
}
