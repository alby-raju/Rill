import CryptoKit
import Darwin
import Foundation
import RillCore

final class TerminalSession {
    let encrypted: PersistentCookieSession?
    let jar: CookieJar
    let readOnly: Bool

    init(_ options: TerminalOptions, request: TerminalRequest, editing: Bool = false) throws {
        readOnly = options.has("offline") || (options.has("session-read-only") && !editing)
        guard let value = options.value("session") ?? options.value("session-read-only") else {
            encrypted = nil
            jar = CookieJar()
            return
        }
        guard !value.isEmpty,
            !["no", "false"].contains(options.value("verify")?.lowercased() ?? ""),
            request.header("Cookie") == nil
        else {
            throw CLIError.usage(
                "Sessions require verification enabled and no explicit Cookie.")
        }
        let directory = options.configDirectory.appendingPathComponent("sessions")
        let file: URL
        if value.contains("/") {
            file = URL(fileURLWithPath: value).standardizedFileURL
        } else {
            guard value.utf8.count <= 80,
                value.utf8.allSatisfy({
                    (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
                        || $0 == 45 || $0 == 95
                })
            else { throw CLIError.usage("Use a session name or an explicit path.") }
            let origin =
                "\(request.url.scheme!)://\(request.url.host()!.lowercased()):\(request.url.port ?? (request.url.scheme == "https" ? 443 : 80))"
            let prefix = SHA256.hash(data: Data(origin.utf8)).map { String(format: "%02x", $0) }
                .joined()
            file = directory.appendingPathComponent(prefix + "-" + value + ".rill")
        }
        let key =
            options.value("session-key-file").map { URL(fileURLWithPath: $0) }
            ?? directory.appendingPathComponent("session.key")
        var existing = stat()
        if (readOnly || options.has("session-read-only")) && lstat(file.path, &existing) != 0 {
            if errno == ENOENT && options.has("offline") && options.has("session") {
                encrypted = nil
                jar = CookieJar()
                return
            }
            throw CLIError.usage("Read-only session does not exist.")
        }
        if !readOnly {
            if !value.contains("/") || !options.has("session-key-file") {
                try FileManager.default.createDirectory(
                    at: directory, withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
            }
            if !options.has("session-key-file") && !FileManager.default.fileExists(atPath: key.path)
            {
                let fd = Darwin.open(
                    key.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
                guard fd >= 0 else { throw CookieSessionError.writeFailed }
                let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                defer { try? handle.close() }
                let hex = SymmetricKey(size: .bits256).withUnsafeBytes {
                    $0.map { String(format: "%02x", $0) }.joined()
                }
                try handle.write(contentsOf: Data(hex.utf8))
            }
        }
        let paths =
            [key, file, file.appendingPathExtension("lock")]
            + (options.value("output").map { [URL(fileURLWithPath: $0)] } ?? [])
        guard
            Set(paths.map { $0.standardizedFileURL.resolvingSymlinksInPath().path }).count
                == paths.count
        else {
            throw CLIError.usage("Session, key and output must be distinct.")
        }
        let canPersist = !readOnly && request.url.scheme == "https"
        let persisted = request.fields.map { $0.name.lowercased() }.filter {
            canPersist && !request.defaults.contains($0)
                && CookieSessionScope.validHeader($0)
        }
        let session = try PersistentCookieSession(
            file: file, keyFile: key, persistHeaders: Set(persisted), terminal: true,
            readOnly: readOnly)
        guard !readOnly || session.hasStoredSession else { throw CookieSessionError.invalid }
        encrypted = session
        jar = session.jar
    }

    func prepare(_ message: inout TerminalRequest) throws {
        var native = URLRequest(url: message.url)
        var edited = Set<String>()
        var extras = encrypted?.extraValues ?? [:]
        for field in message.fields where !message.defaults.contains(field.name.lowercased()) {
            let key = field.name.lowercased()
            if edited.insert(key).inserted {
                native.setValue(field.value, forHTTPHeaderField: field.name)
                extras.removeValue(forKey: key)
            } else if CookieSessionScope.validHeader(key) {
                extras[key, default: []].append(field.value)
            }
        }
        try jar.prepare(&native, insecure: false)
        if let encrypted, message.url.scheme == "https" {
            if let credentials = message.credentials {
                if !readOnly {
                    var headers = encrypted.editingHeaders
                    headers.removeValue(forKey: "authorization")
                    try encrypted.replaceHeaders(headers)
                    try encrypted.replaceDigest(credentials)
                }
            } else if message.header("Authorization") != nil {
                if !readOnly { try encrypted.replaceDigest(nil) }
            } else if !message.unset.contains("authorization") {
                message.credentials = encrypted.digest
            }
            if !readOnly { try encrypted.replaceExtras(extras) }
        }
        for (name, value) in native.allHTTPHeaderFields ?? [:] {
            let key = name.lowercased()
            if key == "authorization" && message.credentials != nil { continue }
            if message.defaults.remove(key) != nil {
                message.fields.removeAll { $0.name.lowercased() == key }
            }
            if message.header(name) == nil && !message.unset.contains(key) {
                try message.put(name, value)
                for item in extras[key] ?? [] { try message.put(name, item) }
            }
        }
    }

    func receive(_ fields: [Field], for url: URL) {
        for field in fields where field.name.lowercased() == "set-cookie" {
            for cookie in HTTPCookie.cookies(
                withResponseHeaderFields: ["Set-Cookie": field.value], for: url)
            {
                guard let host = url.host()?.lowercased() else { continue }
                let domain = cookie.domain.lowercased()
                guard
                    domain == host
                        || (domain.hasPrefix(".")
                            && (host == domain.dropFirst() || host.hasSuffix(domain)))
                else { continue }
                jar.store(cookie)
            }
        }
    }
}
