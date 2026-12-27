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
                "Enter the server in Test setup or include one HTTP or HTTPS address in your message."
            case .ambiguous: "Use one destination at a time. Remove the extra address."
            case .sensitive:
                "Keep credentials, file references and private data out of chat. Select the file in Test setup instead."
            case .invalid:
                "Use a full HTTP or HTTPS address without credentials, query or fragment."
            case .punctuation:
                "Remove punctuation after the URL or enter the exact address in Test setup."
            case .path:
                "This source already supplies the request paths. Enter just the server, such as https://api.example.com."
            }
        }
    }

    public init(message: String, address fallback: String, allowPath: Bool) throws {
        guard !message.isEmpty, message.utf8.count <= 4096,
            !message.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0) && $0 != "\n"
            }),
            !message.contains("@"), !message.contains("{{"),
            message.range(
                of:
                    #"(?i)(?:bearer\s+|(?:pass(?:word|phrase)|authorization|api[-_ ]?key|token|secret)\s*[:=]|file://|-----BEGIN|(?:^|\s)(?:~?/|\.\.?/))"#,
                options: .regularExpression) == nil
        else { throw Failure.sensitive }
        let regex = try NSRegularExpression(pattern: #"(?i)https?://[^\s]+"#)
        let matches = regex.matches(in: message, range: NSRange(message.startIndex..., in: message))
        guard matches.count <= 1 else { throw Failure.ambiguous }
        var text = message
        var address = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = matches.first, let range = Range(match.range, in: message) {
            address = String(message[range])
            if let last = address.last, ".,;:!)".contains(last) { throw Failure.punctuation }
            text.replaceSubrange(range, with: "the selected server")
        }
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
        self.instruction = text
    }
}
