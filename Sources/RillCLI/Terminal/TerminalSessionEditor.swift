import Foundation
import RillCore

/// Offline edits share the sender's key selection, origin binding, exclusive
/// session lock and revision-checked atomic save. No values appear on argv.
enum TerminalSessionEditor {
    private static let usage = """
        rill httpie cli sessions ACTION --origin https://HOST[:PORT] --session NAME|PATH [--session-key-file FILE]
          inspect
          import --file SESSION_JSON
          set-header --name NAME --file VALUE_FILE
          remove-header --name NAME
          set-cookie --name NAME --file VALUE_FILE [--path /]
          remove-cookie --name NAME [--path /]
        Input files must be owned, single-link regular files with mode 0600.
        Import creates a fresh session. Cookie edits use exact names and paths.
        """
    private static let invalid = CookieSessionError.invalid

    static func run(_ arguments: [String]) async throws -> Int32 {
        if arguments.isEmpty || arguments == ["--help"] {
            print(usage)
            return 0
        }
        do {
            try await edit(arguments)
            return 0
        } catch is CancellationError { throw CancellationError() } catch CookieSessionError.busy {
            throw CLIError.usage("Session is locked by another process.")
        } catch CookieSessionError.originMismatch {
            throw CLIError.usage("The session belongs to another origin.")
        } catch CookieSessionError.writeFailed { throw CLIError.runtime } catch {
            throw CLIError.usage(
                "Session operation rejected. Check the origin, file permissions, supported fields and session name. Values omitted.\n"
                    + usage)
        }
    }

    private static func edit(_ arguments: [String]) async throws {
        guard let action = arguments.first, arguments.count <= 13,
            !arguments.count.isMultiple(of: 2)
        else { throw invalid }
        var required: Set<String> = ["--origin", "--session"]
        var optional: Set<String> = ["--session-key-file"]
        switch action {
        case "inspect": break
        case "import": required.insert("--file")
        case "set-header", "remove-header", "set-cookie", "remove-cookie":
            required.insert("--name")
            if action.hasPrefix("set-") { required.insert("--file") }
            if action.hasSuffix("-cookie") { optional.insert("--path") }
        default: throw invalid
        }
        var options: [String: String] = [:]
        for i in stride(from: 1, to: arguments.count, by: 2) {
            let key = arguments[i]
            let value = arguments[i + 1]
            guard options[key] == nil, !value.isEmpty, value.utf8.count <= 8192,
                required.contains(key) || optional.contains(key)
            else { throw invalid }
            options[key] = value
        }
        guard required.isSubset(of: options.keys), let origin = options["--origin"],
            let name = options["--session"],
            let address = URLComponents(string: origin), address.scheme == "https",
            let host = address.host?.lowercased(), validHost(host),
            address.user == nil, address.password == nil, address.query == nil,
            address.fragment == nil, ["", "/"].contains(address.percentEncodedPath),
            (1...65535).contains(address.port ?? 443), !origin.hasSuffix(":"),
            !origin.hasSuffix(":/"),
            let url = address.url
        else { throw invalid }

        var headers: [String: String] = [:]
        var cookies: [HTTPCookie] = []
        var digest: String?
        var extraValues: [String: [String]] = [:]
        let key = options["--name"] ?? ""
        let path = options["--path"] ?? "/"
        let existing = action == "inspect" || action.hasPrefix("remove-")
        let flag = existing ? "--session-read-only=" : "--session="
        var tokens = ["--no-config", "--ignore-stdin", "--ignore-netrc", flag + name]
        if let keyFile = options["--session-key-file"] {
            tokens.append("--session-key-file=" + keyFile)
        }
        if let file = options["--file"] {
            let data = try PersistentCookieSession.editingInput(
                URL(fileURLWithPath: file), json: action == "import")
            // Let TerminalSession apply its input/key/lock alias protection.
            tokens.append("--output=" + file)
            if action == "import" {
                (headers, cookies, digest) = try decode(data, host: host, extras: &extraValues)
            } else {
                var bytes = data
                if bytes.last == 10 {
                    bytes.removeLast()
                    if bytes.last == 13 { bytes.removeLast() }
                }
                guard let value = String(data: bytes, encoding: .utf8) else { throw invalid }
                if action == "set-header" {
                    try insert(key, value, into: &headers)
                } else {
                    cookies = [
                        try cookie(key, value, host: host, path: path, secure: true, expiry: nil)
                    ]
                }
            }
        }
        tokens.append(origin)
        let parsed = try TerminalOptions("https", tokens)
        let request = try await TerminalRequest(parsed)
        guard request.url == url else { throw invalid }
        let session = try TerminalSession(parsed, request: request, editing: action != "inspect")
        guard let encrypted = session.encrypted, !existing || encrypted.hasStoredSession,
            action != "import" || !encrypted.hasStoredSession
        else { throw invalid }
        var probe = URLRequest(url: url)
        try encrypted.jar.prepare(&probe, insecure: false)
        var edited = encrypted.editingHeaders
        if action != "import" { extraValues = encrypted.extraValues }
        if action.hasSuffix("-header") { extraValues.removeValue(forKey: key.lowercased()) }
        switch action {
        case "inspect": break
        case "remove-header":
            guard HTTPEncoding.isHeaderName(key),
                edited.removeValue(forKey: key.lowercased()) != nil
                    || (key.lowercased() == "authorization" && encrypted.digest != nil)
            else { throw invalid }
        case "set-cookie", "remove-cookie":
            let matches = session.jar.cookies.filter { $0.name == key && $0.path == path }
            guard matches.count <= 1, action != "remove-cookie" || !matches.isEmpty else {
                throw invalid
            }
            for item in matches { session.jar.remove(item) }
        default: break
        }
        if action != "inspect" {
            edited.merge(headers) { _, new in new }
            try encrypted.replaceHeaders(edited)
            if action == "import"
                || key.lowercased() == "authorization" && action.hasSuffix("-header")
            {
                try encrypted.replaceDigest(digest)
            }
            try encrypted.replaceExtras(extraValues)
            let expected = session.jar.cookies.count + cookies.count
            guard expected <= 128 else { throw invalid }
            for item in cookies { session.jar.store(item) }
            guard session.jar.cookies.count == expected else { throw invalid }
            try encrypted.save()
        }
        if encrypted.digest != nil { edited["authorization"] = "[redacted]" }
        let report: [String: Any] = [
            "headers": edited.keys.sorted().flatMap { key in
                Array(
                    repeating: ["name": key, "value": "[redacted]"],
                    count: 1 + (extraValues[key]?.count ?? 0))
            },
            "cookies": session.jar.cookies.map(\.name).sorted().map {
                ["name": $0, "value": "[redacted]"]
            },
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
        try FileHandle.standardOutput.write(contentsOf: data + Data([10]))
    }

    private static func validHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.utf8.count <= 255 else { return false }
        if host.contains(":") {
            return host.utf8.allSatisfy { byte in
                (48...57).contains(byte) || (97...102).contains(byte)
                    || [46, 58, 91, 93].contains(byte)
            }
        }
        return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            (1...63).contains(label.utf8.count) && !label.hasPrefix("-") && !label.hasSuffix("-")
                && label.utf8.allSatisfy {
                    (48...57).contains($0) || (97...122).contains($0) || $0 == 45
                }
        }
    }

    private static func insert(
        _ name: String, _ value: String, into headers: inout [String: String]
    ) throws {
        let key = name.lowercased()
        guard HTTPEncoding.isHeaderName(name), CookieSessionScope.validHeader(key),
            headers[key] == nil,
            headers.count < 32, !value.isEmpty, value.utf8.count <= 8192,
            !value.utf8.contains(where: { $0 < 32 || $0 == 127 })
        else { throw invalid }
        headers[key] = value
    }

    private static func cookie(
        _ name: String, _ value: String, host: String, path: String, secure: Bool, expiry: Date?
    ) throws -> HTTPCookie {
        guard HTTPEncoding.isHeaderName(name), !name.hasPrefix("$"),
            name.utf8.count + value.utf8.count + host.utf8.count + path.utf8.count <= 8192,
            value.utf8.allSatisfy({ (33...126).contains($0) && ![34, 44, 59, 92].contains($0) }),
            path.hasPrefix("/"), !path.contains(";"),
            !path.utf8.contains(where: { $0 < 32 || $0 == 127 }),
            !name.hasPrefix("__Secure-") || secure,
            !name.hasPrefix("__Host-") || (secure && path == "/")
        else { throw invalid }
        var properties: [HTTPCookiePropertyKey: Any] = [
            .domain: host, .path: path, .name: name, .value: value,
        ]
        if secure { properties[.secure] = "TRUE" }
        if let expiry { properties[.expires] = expiry }
        guard let result = HTTPCookie(properties: properties),
            result.name == name, result.value == value, result.path == path,
            result.domain == host, result.isSecure == secure, result.expiresDate == expiry
        else { throw invalid }
        return result
    }

    private static func decode(_ data: Data, host: String, extras: inout [String: [String]]) throws
        -> (
            [String: String], [HTTPCookie], String?
        )
    {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            Set(object.keys) == ["__meta__", "headers", "cookies", "auth"],
            let metadata = object["__meta__"] as? [String: String],
            metadata["httpie"] == "3.2.4",
            Set(metadata.keys).isSubset(of: ["httpie", "about", "help"]),
            let fields = object["headers"] as? [[String: String]], fields.count <= 32,
            let auth = object["auth"] as? [String: Any],
            let records = object["cookies"] as? [[String: Any]], records.count <= 128
        else { throw invalid }
        var headers: [String: String] = [:]
        for field in fields {
            guard field.count == 2, let name = field["name"], let value = field["value"] else {
                throw invalid
            }
            let key = name.lowercased()
            if headers[key] != nil {
                guard HTTPEncoding.canCombine(key), !value.isEmpty, value.utf8.count <= 8192,
                    !value.utf8.contains(where: { $0 < 32 || $0 == 127 })
                else { throw invalid }
                extras[key, default: []].append(value)
            } else {
                try insert(name, value, into: &headers)
            }
        }
        var digest: String?
        if let value = try authorization(auth) {
            guard headers["authorization"] == nil, fields.count < 32 else { throw invalid }
            if auth["type"] as? String == "digest" {
                guard headers.count < 32, value.utf8.count <= 8192 else { throw invalid }
                digest = value
            } else {
                try insert("authorization", value, into: &headers)
            }
        }
        var cookies: [HTTPCookie] = []
        for record in records {
            guard
                Set(record.keys).isSubset(of: [
                    "name", "value", "path", "secure", "expires", "domain",
                ]),
                let name = record["name"] as? String, let value = record["value"] as? String,
                let path = record["path"] as? String,
                let secure = record["secure"] as? NSNumber,
                CFGetTypeID(secure) == CFBooleanGetTypeID(),
                !cookies.contains(where: { $0.name == name && $0.path == path })
            else { throw invalid }
            if let domain = record["domain"], !(domain is NSNull) {
                guard let text = (domain as? String)?.lowercased(),
                    text.isEmpty || text == host || text == "." + host
                        || (text.hasPrefix(".") && text.dropFirst().contains(".")
                            && host.hasSuffix(text)
                            && !host.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }))
                else { throw invalid }
            }
            var expiry: Date?
            if let timestamp = record["expires"], !(timestamp is NSNull) {
                guard let number = timestamp as? NSNumber,
                    CFGetTypeID(number) != CFBooleanGetTypeID(),
                    number.doubleValue.rounded() == number.doubleValue,
                    number.doubleValue > Date().timeIntervalSince1970,
                    number.doubleValue < 253402300800
                else { throw invalid }
                expiry = Date(timeIntervalSince1970: number.doubleValue)
            }
            cookies.append(
                try cookie(
                    name, value, host: host, path: path, secure: secure.boolValue, expiry: expiry))
        }
        return (headers, cookies, digest)
    }

    private static func authorization(_ auth: [String: Any]) throws -> String? {
        if auth.isEmpty
            || (auth["type"] is NSNull
                && Set(auth.keys).isSubset(of: ["type", "username", "password", "raw_auth"])
                && auth.values.allSatisfy({ $0 is NSNull }))
        {
            return nil
        }
        if auth["type"] as? String == "bearer", auth.count == 2,
            let token = auth["raw_auth"] as? String, !token.isEmpty,
            token.utf8.allSatisfy({ (33...126).contains($0) })
        {
            return "Bearer " + token
        }
        guard let type = auth["type"] as? String, ["basic", "digest"].contains(type) else {
            throw invalid
        }
        let pair: String
        if auth.count == 2, let raw = auth["raw_auth"] as? String, raw.contains(":"),
            !raw.contains("\\")
        {
            pair = raw
        } else if auth.count == 3, let username = auth["username"] as? String,
            !username.contains(":"), let password = auth["password"] as? String
        {
            pair = username + ":" + password
        } else {
            throw invalid
        }
        guard pair.utf8.allSatisfy({ (32...126).contains($0) }) else { throw invalid }
        return type == "digest" ? pair : "Basic " + Data(pair.utf8).base64EncodedString()
    }
}
