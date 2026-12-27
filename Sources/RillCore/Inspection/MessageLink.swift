import Foundation

public struct MessageLink: Sendable, Equatable {
    public let range: NSRange
    public let url: URL

    /// Resolve editor links from the same template and path syntax as Send. Never
    /// use auth, cookies, files, masked values or the original query as a base.
    public static func editorBase(
        for request: RequestDraft, environment: Environment?, defaultScheme: String = "https"
    ) -> String? {
        guard request.url.utf8.count <= 8192,
            !(request.pathParameters ?? []).contains(where: { $0.enabled && $0.isMasked == true })
        else { return nil }
        var input = request
        input.url = String(request.url.prefix { $0 != "?" && $0 != "#" })
        guard
            let address = try? CommandImporter.desktopAddress(
                input.url, defaultScheme: defaultScheme)
        else { return nil }
        input.url = address
        let values = WorkflowEngine.variables(in: environment)
        let protected = Set(
            (environment?.variables ?? []).compactMap {
                $0.isMasked == true || HTTPEncoding.isSensitiveField($0.name) ? $0.name : nil
            })
        guard
            let expanded = try? RequestPathParameters.resolve(
                input,
                expand: {
                    try VariableExpansion.resolve($0, values: values, protected: protected)
                }), let url = resolve(expanded, against: nil),
            var components = URLComponents(url: url, resolvingAgainstBaseURL: true)
        else { return nil }
        components.query = nil
        components.fragment = nil
        return components.url?.absoluteString
    }

    /// Text can come from an untrusted response. Detect only HTTP(S) and
    /// explicit path references. HTML hrefs may additionally use bare paths.
    public static func resolve(_ text: String, against base: String?, relative: Bool = false)
        -> URL?
    {
        let target = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty, target.utf8.count <= 8192, !target.contains("\\"),
            !target.contains("{"), !target.contains("}"),
            target.rangeOfCharacter(from: .controlCharacters) == nil
        else { return nil }
        let absolute =
            target.lowercased().hasPrefix("https://") || target.lowercased().hasPrefix("http://")
        guard
            absolute || relative || target.hasPrefix("/") || target.hasPrefix("./")
                || target.hasPrefix("../")
        else { return nil }
        let origin = absolute ? nil : base.flatMap { resolve($0, against: nil) }
        guard absolute || origin != nil,
            let url = URL(string: target, relativeTo: origin)?.absoluteURL,
            let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
            let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = components.host, !host.isEmpty,
            components.user == nil, components.password == nil,
            components.port.map({ (1...65535).contains($0) }) ?? true
        else { return nil }
        return url
    }

    private static let token = try! NSRegularExpression(
        pattern:
            #"(?i)(?:^|[\s\x22'\x60(<=>\[])(?:((?:https?:\\?/\\?/|\.{0,2}\\?/)(?:[^\s\x22'\x60<>\\{}]|\\/)+))"#
    )

    public static func find(in text: String, baseURL: String?) -> [MessageLink] {
        let source = text as NSString
        var links = [MessageLink]()
        token.enumerateMatches(in: text, range: NSRange(location: 0, length: source.length)) {
            match, _, stop in
            guard let match, !Task.isCancelled, links.count < 4096 else {
                stop.pointee = true
                return
            }
            var range = match.range(at: 1)
            guard range.length <= 8192 else { return }
            if NSMaxRange(range) < source.length,
                [123, 125].contains(source.character(at: NSMaxRange(range)))
            {
                return
            }
            var value = source.substring(with: range).replacingOccurrences(of: #"\/"#, with: "/")
            if value.hasPrefix("/"), range.location > 0,
                source.character(at: range.location - 1) == 60, NSMaxRange(range) < source.length,
                source.character(at: NSMaxRange(range)) == 62
            {
                return
            }
            let quoted =
                range.location > 0
                && [34, 39, 96].contains(source.character(at: range.location - 1))
            if !quoted {
                while let last = value.last, ".,;:!)]".contains(last) {
                    value.removeLast()
                    range.length -= 1
                }
            }
            guard let url = resolve(value, against: baseURL) else { return }
            links.append(MessageLink(range: range, url: url))
        }
        return links
    }
}

public enum ResponseLinkAction: Sendable {
    case newDraft, duplicateDraft, duplicateInCollection

    /// Stage all mutations together so a full tab strip or invalid workspace
    /// cannot leave an unopenable duplicate behind.
    @discardableResult
    public func apply(
        _ url: URL, source: UUID, session: inout EditorSessionState, workspace: inout Workspace
    ) throws -> UUID {
        guard let destination = MessageLink.resolve(url.absoluteString, against: nil) else {
            throw MessageToolError.unsafeLink
        }
        var document = workspace
        var editor = session
        var request = RequestDraft()
        if self == .newDraft {
            request.bodyMode = RequestBodyMode.none
            request.inheritsCollectionAuth = false
        } else {
            guard let original = session.request(source, in: workspace) else {
                throw EditingError.missingItem
            }
            request = original
            request.id = UUID()
            request.name += " copy"
            request.pathParameters = nil
            request.apiLink = nil
            if self == .duplicateDraft {
                request.detachAsDraft()
            }
        }
        request.url = destination.absoluteString
        if self == .duplicateInCollection {
            guard let collection = request.collectionID,
                document.collections.contains(where: { $0.id == collection }),
                let index = document.requests.firstIndex(where: { $0.id == source })
            else { throw EditingError.missingItem }
            document.requests.insert(request, at: index + 1)
            try editor.open(request.id)
        } else {
            try editor.update(request, savedIn: document)
        }
        try editor.validate(in: document)
        session = editor
        workspace = document
        return request.id
    }
}

extension Exchange {
    /// Header rows in display order, including repeated names. Excludes the status line and body.
    public var responseHeaderFieldsText: String {
        headers.map { "\($0.name): \($0.value)" }.joined(separator: "\r\n")
    }
    public var responseHeaderText: String {
        "HTTP \(status)" + (headers.isEmpty ? "" : "\r\n" + responseHeaderFieldsText)
    }
    /// This is an inspection transcript, not a byte-for-byte wire capture.
    public var responseMessage: Data {
        var result = Data((responseHeaderText + "\r\n\r\n").utf8)
        result.append(body)
        return result
    }
}

extension PreparedRequestSummary {
    public var maskedMessage: String {
        (["\(method) \(url)"] + headers.map { "\($0.name): \($0.value)" }).joined(separator: "\r\n")
    }
}
