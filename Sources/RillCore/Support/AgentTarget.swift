import Foundation

/// The operator picks the destination. Provider output can never set a URL or file.
public struct AgentTarget: Sendable {
    public let origin: String
    public let address: String
    public let instruction: String

    public enum Failure: LocalizedError {
        case missing, ambiguous, sensitive, invalid, path, punctuation
        public var errorDescription: String? {
            switch self {
            case .missing:
                "Which server should I use? Reply with an HTTP or HTTPS address."
            case .ambiguous: "Use one destination at a time. Remove the extra address."
            case .sensitive:
                "Keep credentials, file references and private data out of chat. Attach the JSON file instead."
            case .invalid:
                "Use a full HTTP or HTTPS address without credentials, query or fragment."
            case .punctuation:
                "Remove the punctuation after the URL and send it again."
            case .path:
                "This source already supplies the request paths. Enter just the server, such as https://api.example.com."
            }
        }
    }

    public init(message: String, address fallback: String, allowPath: Bool) throws {
        let parsed = try Self.split(message)
        try self.init(
            instruction: parsed.instruction, address: parsed.address ?? fallback,
            allowPath: allowPath)
    }

    /// Extract the URL before interpreting source words, even if a path contains "collection".
    package static func split(_ message: String, replacement: String = "the selected server") throws
        -> (instruction: String, address: String?)
    {
        guard message.utf8.count <= 4096,
            !message.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0) && $0 != "\n"
            }),
            !message.contains("@"), !message.contains("{{")
        else { throw Failure.sensitive }
        var text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = text.matches(of: #/(?i)https?://[^\s]+/#)
        guard matches.count <= 1 else { throw Failure.ambiguous }
        var address: String?
        if let match = matches.first {
            let candidate = String(text[match.range])
            if let last = candidate.last, ".,;:!)".contains(last) { throw Failure.punctuation }
            address = candidate
            text.replaceSubrange(match.range, with: replacement)
        }
        // A bare JSON filename is a reference, never a grant. Do not disclose it or
        // permit removal of a directory component, URL suffix or credential assignment.
        text = text.replacingOccurrences(
            of: #"(?i)(?<!\S)[\p{L}\p{N}_-]{1,96}\.json(?=\s|[,.?!]?$)"#,
            with: "[file]", options: .regularExpression)
        // Allow questions about authentication, media types and status codes. Reject likely
        // credential values, file references, shell syntax and extra addresses before any model.
        // A slash surrounded by spaces between words is punctuation. Ignore it
        // only while checking for private data. Preserve the entire instruction.
        let prose = text.replacingOccurrences(
            of: #"(?<=[\p{L}\p{N}]) +/ +(?=[\p{L}\p{N}])"#,
            with: " ", options: .regularExpression
        ).replacingOccurrences(
            of: #"(?i)\b(application|text)/(json|xml|plain|html|graphql|x-www-form-urlencoded)\b"#,
            with: "media type", options: .regularExpression)
        let privateValue =
            #"\b(?:pass(?:word|phrase)|authorization|api[-_ ]?keys?|tokens?|secrets?|cookies?|credentials?|bearer)\b"#
        let authDiscussion = prose.replacingOccurrences(
            of: #"(?i)\bcookie manager\b"#, with: "storage settings", options: .regularExpression
        ).replacingOccurrences(
            of:
                #"(?i)\b(authorization|cookie|bearer|api[-_ ]?key|access|refresh)\s+(headers?|tokens?|authentication)\b"#,
            with: "authorization", options: .regularExpression)
        // For an isolated assignment operator, the only shareable right-hand
        // side is a standard HTTP method. Keep the original credential screening
        // independent so a credential assignment can never use this exception.
        let methods = HTTPMethod.allCases.map {
            NSRegularExpression.escapedPattern(for: $0.rawValue)
        }.joined(separator: "|")
        let syntax = authDiscussion.replacingOccurrences(
            of: #"(?<=[\p{L}\p{N}]) += +(?=(?:"# + methods + #")[.?!,]?$)"#,
            with: " ", options: .regularExpression)
        guard !text.isEmpty, text.utf8.count <= 3072,
            syntax.range(
                of: #"(?i)[/\\=~$|\x60;]|\.\w|--|\b[a-z0-9_-]{32,}\b"#, options: .regularExpression)
                == nil,
            authDiscussion.range(
                of: "(?i)" + privateValue
                    + #"\s*["']?\s*(?:[:=]|\bis\s+|\b(?!(?:expired|missing|invalid|rejected|needed|required|authentication|configured|work|works|handled|header|headers|fail|fails|and|or|in|on|for|to|with|from|does)\b)[A-Za-z0-9_-]{3,}\b)"#,
                options: .regularExpression) == nil
        else { throw Failure.sensitive }
        return (text, address)
    }

    package init(instruction: String, address input: String, allowPath: Bool) throws {
        let address = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { throw Failure.missing }
        guard address.utf8.count <= 4096, !address.contains("\\"),
            let parts = URLComponents(string: address, encodingInvalidCharacters: false),
            parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
            parts.host != nil, !address.contains("{{")
        else { throw Failure.invalid }
        guard allowPath || ["", "/"].contains(parts.percentEncodedPath) else { throw Failure.path }
        var base = parts
        base.percentEncodedPath = ""
        guard let origin = base.string, (try? RunServer(origin)) != nil else {
            throw Failure.invalid
        }
        self.origin = origin
        self.address = address
        self.instruction = instruction
    }
}
