import Darwin
import Foundation
import RillCore

enum TerminalCommand {
    static func run(_ command: String, _ arguments: [String]) async throws -> Int32 {
        if command == "httpie" {
            if arguments == ["cli", "export-args"] {
                let names = TerminalOptions.switches.union(TerminalOptions.parameters)
                    .union(["no-sorted", "no-unsorted"])
                let keys = ["METHOD", "URL", "REQUEST_ITEM"] + names.sorted()
                let rows: [[String: Any]] = keys.map { key in
                    let positional = ["METHOD", "URL", "REQUEST_ITEM"].contains(key)
                    var names = [positional ? key : "--" + key]
                    if let short = TerminalOptions.aliases.first(where: { $0.value == key })?
                        .key
                    {
                        names.append("-" + short)
                    }
                    var item: [String: Any] = ["options": names]
                    if positional {
                        item["is_positional"] = true
                        item["metavar"] = key
                        if key != "URL" { item["is_optional"] = true }
                        if key == "REQUEST_ITEM" { item["is_variadic"] = true }
                    } else if TerminalOptions.parameters.contains(key) {
                        item["metavar"] = key.uppercased().replacingOccurrences(of: "-", with: "_")
                    }
                    return item
                }
                let groups: [[String: Any]] = [
                    [
                        "name": "Request", "args": Array(rows.prefix(3)),
                        "is_mutually_exclusive": false,
                    ],
                    [
                        "name": "Options", "args": Array(rows.dropFirst(3)),
                        "is_mutually_exclusive": false,
                    ],
                ]
                let spec: [String: Any] = [
                    "name": "rill http", "description": help, "groups": groups,
                ]
                let manifest: [String: Any] = ["version": "0.0.1a0", "spec": spec]
                let data = try JSONSerialization.data(
                    withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
                try FileHandle.standardOutput.write(contentsOf: data + Data([10]))
                return 0
            }
            return try await TerminalIntegration.run(arguments)
        }
        let options = try TerminalOptions(command, arguments)
        if options.has("version") {
            print(RillVersion.number)
            return 0
        }
        if options.has("manual") || options.has("help") || arguments.isEmpty {
            print(help)
            if options.has("manual") { print(manual) }
            return 0
        }
        do {
            return try await execute(options)
        } catch is CancellationError { throw CancellationError() } catch {
            if options.has("traceback") {
                let detail = Thread.callStackSymbols.prefix(30).joined(separator: "\n")
                try FileHandle.standardError.write(contentsOf: Data((detail + "\n").utf8))
            }
            if options.has("debug") {
                try FileHandle.standardError.write(
                    contentsOf: Data("Failed: \(String(describing:type(of:error)))\n".utf8))
            }
            if options.count("quiet") >= 2 { return error is CLIError ? 1 : 2 }
            throw error
        }
    }

    static func execute(_ options: TerminalOptions) async throws -> Int32 {
        let original = fcntl(STDOUT_FILENO, F_GETFL)
        guard original >= 0, fcntl(STDOUT_FILENO, F_SETFL, original | O_NONBLOCK) == 0 else {
            throw CLIError.runtime
        }
        defer { _ = fcntl(STDOUT_FILENO, F_SETFL, original) }
        let display = try TerminalDisplay(options)
        var request = try await TerminalRequest(options)
        if options.has("debug") {
            try FileHandle.standardError.write(
                contentsOf: Data(
                    "Rill \(RillVersion.number) · \(request.method) · \(request.fields.count) headers · \(request.body.data.count) buffered bytes\n"
                        .utf8))
        }
        if options.has("offline") {
            guard !options.has("session"), !options.has("session-read-only") else {
                throw CLIError.usage("Offline requests cannot read sessions.")
            }
            try display.request(request, selection: options.selection)
            return 0
        }
        var active = options
        var session = try TerminalSession(options, request: request)
        let deadline = ContinuousClock.now.advanced(by: .seconds(options.timeout))
        let hops = try options.integer("max-redirects", default: 30, range: 0...100)
        var sink: ResponseFileSink?
        if options.has("continue") || options.has("resume-etag") {
            guard request.method == "GET", !request.body.exists, options.has("download"),
                let path = options.value("output"),
                !path.isEmpty, !options.has("follow")
            else {
                throw CLIError.usage(
                    "Resume requires GET, --download, --output FILE and no redirects.")
            }
            let tag = options.value("resume-etag")
            let file = try ResponseFileSink(
                destination: URL(fileURLWithPath: path), overwrite: false, resumeETag: tag,
                verifyExistingPrefix: tag == nil)
            if tag == nil {
                var probe = request
                try session.prepare(&probe)
                try probe.put("Range", "bytes=0-\(file.prefixSize-1)")
                try probe.put("Accept-Encoding", "identity")
                let transfer = try TerminalTransfer(
                    active, request: probe, display: display, deadline: deadline, sink: nil)
                transfer.comparing = file
                try transfer.perform()
            }
            var native = URLRequest(url: request.url)
            try file.configure(&native)
            for (name, value) in native.allHTTPHeaderFields ?? [:] { try request.put(name, value) }
            sink = file
        }
        for number in 0...hops {
            var outgoing = request
            try session.prepare(&outgoing)
            let transfer = try TerminalTransfer(
                active, request: outgoing, display: display, deadline: deadline, sink: sink)
            try transfer.perform()
            session.receive(transfer.headers, for: request.url)
            guard let next = transfer.redirect else {
                if !session.readOnly { try session.encrypted?.save() }
                if options.has("check-status") || options.has("download") {
                    switch transfer.status {
                    case 300...399: return 3
                    case 400...499: return 4
                    case 500...599: return 5
                    default: break
                    }
                }
                return 0
            }
            guard number < hops else { return 6 }
            let changeToGet =
                (transfer.status == 303 && request.method != "HEAD")
                || ([301, 302].contains(transfer.status) && request.method == "POST")
            if changeToGet {
                request.method = "GET"
                request.body = TerminalBody()
                request.fields.removeAll {
                    $0.name.lowercased().hasPrefix("content-")
                        || $0.name.lowercased() == "transfer-encoding"
                }
            }
            guard !request.body.streaming else {
                throw CLIError.usage("Cannot replay streamed stdin across a redirect.")
            }
            func origin(_ url: URL) -> String {
                let scheme = url.scheme?.lowercased() ?? ""
                return
                    "\(scheme)://\(url.host()?.lowercased() ?? ""):\(url.port ?? (scheme == "https" ? 443 : 80))"
            }
            if origin(next) != origin(request.url) {
                // Never carry request state across trust boundaries. A bodyless read
                // may restart from scratch, without session, netrc or client identity.
                guard ["GET", "HEAD"].contains(request.method), !request.body.exists,
                    !(request.url.scheme?.lowercased() == "https"
                        && next.scheme?.lowercased() != "https"),
                    !active.has("cert"), !active.has("session"), !active.has("session-read-only"),
                    ["true", "yes"].contains(active.value("verify") ?? "yes")
                else {
                    throw CLIError.usage("Stopped a cross-origin redirect with sensitive state.")
                }
                for key in ["auth", "auth-type", "netrc-file"] { active.settings[key] = nil }
                active.settings["ignore-netrc"] = ["1"]
                request.fields.removeAll()
                request.unset.removeAll()
                request.credentials = nil
                try request.put("Host", (next.host() ?? "") + (next.port.map { ":\($0)" } ?? ""))
                try request.put("User-Agent", "Rill/" + RillVersion.number)
                try request.put("Accept", "*/*")
                session = try TerminalSession(active, request: request)
            }
            request.url = next
        }
        return 6
    }

    static let help = """
        rill http [OPTIONS] [METHOD] URL [ITEM ...]
        rill https [OPTIONS] [METHOD] URL [ITEM ...]
        Examples
          rill http --offline PROPFIND :8000/files X-Tag:one X-Tag:two
          rill https example.test 'tag==two words' 'user[id]:=42'
          rill http --form :8000/upload 'file@image.png;type=image/png'
        These commands print HTTP data and may display secrets. Use rill request for a masked summary.
        Use --manual for options, or rill httpie cli export-args for machine-readable names.
        """
    static let manual = """
        Use Header:value, Header: to remove, Header; for empty, q==value, name=text or name:=JSON.
        Use :@, ==@, =@ or :=@ for text files. @path sends a file. name@path uploads a part.
        GET is implicit without a body, POST with a body. Pipes are read unless -I is supplied.
        -j JSON, -f form, --multipart, --boundary VALUE, --raw TEXT, -x deflate when smaller,
        -xx force deflate, --chunked, --default-scheme http|https, --path-as-is.
        -a USER[:PASSWORD] -A basic|digest|bearer, --ignore-netrc, --netrc-file FILE.
        --verify yes|no|CA_FILE, --ssl auto|tls1.2|tls1.3, --ciphers LIST,
        --cert FILE, --cert-key FILE, --cert-key-pass VALUE (use - to prompt).
        --proxy [http:|https:|all:]URL can repeat. --proxy-bypass HOST, --proxy-ca-cert FILE, --timeout SECONDS,
        --max-headers COUNT, -F follow, --max-redirects COUNT. Sensitive redirects stop.
        --session NAME|PATH or --session-read-only NAME|PATH, optional --session-key-file FILE.
        --offline, -p HBhbm for request headers/body, response headers/body and metadata,
        -P for intermediate messages, --all, -v/-vv verbose, -h headers, -b body, -m meta,
        -q/-qq quiet, -S stream, --pretty all|colors|format|none, --style NAME,
        --format-options json.indent:4,json.sort_keys:true,headers.sort:true, --sorted,
        --unsorted, --response-charset NAME, --response-mime TYPE.
        -o FILE, -d download, -c verify and continue, optional --resume-etag TAG, --overwrite,
        --check-status, --debug, --traceback, --version, --no-config.
        Set default_options in ~/.config/rill/http/config.json or set RILL_HTTP_CONFIG_DIR.
        Use --no-OPTION to clear defaults. Plugins require a separately trusted runtime.
        """
}
