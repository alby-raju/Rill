import Foundation

/// A glossary of product labels. Lookups use only these phrases and the search
/// the user enters here. No request contents, field values or provider calls.
struct RillTerm: Identifiable, Sendable {
    let article: String
    let title: String
    let meaning: String
    let example: String
    let aliases: [String]
    var id: String { title }

    init(
        _ article: String, _ title: String, _ meaning: String, _ example: String,
        aliases: [String] = []
    ) {
        self.article = article
        self.title = title
        self.meaning = meaning
        self.example = example
        self.aliases = aliases
    }

    static let all = runTerms + settingsTerms + requestTerms + connectionTerms + workspaceTerms

    private static let labels = Dictionary(
        all.map { ($0.title, $0) }, uniquingKeysWith: { first, _ in first })

    static func named(_ label: String) -> Self? { labels[label] }

    private static func words(_ string: String) -> [String] {
        string.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func matches(_ query: String, near article: String) -> [Self] {
        let tokens = words(query)
        let nearby = all.filter { $0.article == article }
        let rest = all.filter { $0.article != article }.sorted { $0.title < $1.title }
        let ordered = nearby + rest
        guard !tokens.isEmpty else { return ordered }
        // Return opens the first result. An abbreviation like SSE must outrank
        // the same letters inside another label, even in the active section.
        var exact = [Self]()
        var aliases = [Self]()
        var direct = [Self]()
        var related = [Self]()
        for term in ordered {
            let title = words(term.title)
            if title == tokens {
                exact.append(term)
                continue
            }
            let alternate = term.aliases.map(words)
            if alternate.contains(tokens) {
                aliases.append(term)
                continue
            }
            let label = (title + alternate.flatMap { $0 }).joined(separator: " ")
            if tokens.allSatisfy({ label.contains($0) }) {
                direct.append(term)
            } else {
                let full = label + " " + term.meaning.lowercased() + " " + term.example.lowercased()
                if tokens.allSatisfy({ full.contains($0) }) { related.append(term) }
            }
        }
        return exact + aliases + direct + related
    }

    private static let runTerms: [Self] = [
        .init(
            "runner", "Use run-local cookies",
            "Reuse cookies from earlier responses during this run, even across iterations. Each environment starts empty and discards its cookies when the run ends.",
            "Turn this on if a login sets a cookie the next request needs. Cookie Manager stays separate.",
            aliases: ["session", "cookie jar", "login"]),
        .init(
            "runner", "Stop on failure",
            "Stop the collection if a request still fails after its retries. This skips the remaining requests and iterations in that environment.",
            "Leave this on when later steps need a successful login. Turn it off to collect failures from independent checks."
        ),
        .init(
            "runner", "Iterations",
            "How many times to run the whole collection in each environment.",
            "Three iterations of four requests normally make twelve sends, before retries or workflow branches."
        ),
        .init(
            "runner", "Delay",
            "The pause in milliseconds between requests, including the first request of the next iteration.",
            "Use 1000 for a one-second pause. Retry delay controls the pause before another attempt at the same request."
        ),
        .init(
            "runner", "Retries",
            "How many extra attempts Rill can make when a request fails.",
            "Two retries allow up to three sends. Leave this at zero if repeating an action could create a duplicate order."
        ),
        .init(
            "runner", "Retry delay",
            "The wait in milliseconds before repeating a failed request.",
            "With retries enabled, use 500 to wait half a second between attempts."),
        .init(
            "runner", "Execution limit",
            "The maximum number of attempts in one environment, including retries and steps repeated by a workflow.",
            "Set a small limit while testing a loop. A limit of 10 stops an eleventh attempt."),
        .init(
            "runner", "Environment matrix",
            "Runs the same collection against several environments. Each resolves its own variables.",
            "Compare the same checks in Development and Staging. Verify both destinations first."),
        .init(
            "runner", "Concurrent environments",
            "How many environments can run the collection at the same time.",
            "Set this to 1 to test each environment in turn. A higher value can increase traffic."),
        .init(
            "runner", "Load test",
            "Sends the same request repeatedly to measure response times and failures.",
            "Start with a few read-only requests on a server you have permission to test."),
        .init(
            "runner", "Requests",
            "The total number of sends planned for this load test.",
            "With 20 requests and concurrency set to 2, Rill sends 20 in total, up to two at once."),
        .init(
            "runner", "Concurrency",
            "The largest number of requests that can be in progress at once.",
            "Use 1 to wait for each reply before sending the next request."),
        .init(
            "runner", "Ramp",
            "Spreads the planned start times over this many milliseconds. Busy workers can delay a start.",
            "Use 5000 to spread starts over five seconds. Zero starts requests as soon as capacity allows."
        ),
        .init(
            "runner", "Requests / s",
            "The average number of requests that finished each second, including failures.",
            "Compare this with the failure count. A fast error reply still increases this number.",
            aliases: ["throughput"]),
        .init(
            "runner", "P50",
            "The median response time. Half of the completed requests finished within this time.",
            "Compare P50 with P95 to see how a typical request differs from a slow one.",
            aliases: ["median", "percentile"]),
        .init(
            "runner", "P99",
            "The 99th percentile of response times. Roughly one in a hundred requests took longer.",
            "Use a larger sample to see infrequent delays. In a small test P99 can just be the slowest request.",
            aliases: ["percentile"]),
        .init(
            "runner", "P95",
            "The 95th percentile of response times. About 95 out of 100 measured requests finished within this time.",
            "If the average is low but p95 is high, check the slower responses.",
            aliases: ["latency", "percentile"]),
        .init(
            "reports", "Run evidence",
            "The recorded facts behind a request attempt, including the outcome of its checks.",
            "An HTTP 200 can still fail a check. Expand the attempt to see which expectation failed.",
            aliases: ["results", "attempt"]),
    ]

    private static let settingsTerms: [Self] = [
        .init(
            "response", "Preview",
            "How much of a downloaded response Rill shows in the viewer. The download limit still applies.",
            "Click the number and type 1024 to preview up to 1 MiB. Press Return to apply.",
            aliases: ["KB", "KiB", "MB", "MiB", "response limit"]),
        .init(
            "response", "Download",
            "Limits how much response data a send can receive. Preview controls how much you see.",
            "If the response exceeds this limit, check its expected size before increasing the limit.",
            aliases: ["MiB", "response limit"]),
        .init(
            "response", "Follow same-origin redirects on send",
            "Allows Rill to follow a redirect when the scheme, host and port stay the same.",
            "A move from /old to /new on the same server can qualify. A different port changes the origin."
        ),
        .init(
            "history", "Exchanges to keep",
            "An exchange is a request and its response. This limits how many recent exchanges Rill keeps in memory.",
            "Set this to zero to disable session history. Snapshots have their own settings."),
        .init(
            "history", "Total body storage",
            "The combined space available for saved response bodies in this section.",
            "The session limit covers responses in memory. The snapshot limit covers responses saved on this Mac."
        ),
        .init(
            "history", "Record snapshots on this Mac",
            "Keeps response records after you quit Rill. Existing snapshots remain when you turn recording off.",
            "Use snapshots to revisit an earlier response after restarting Rill."),
        .init(
            "history", "Snapshots to keep",
            "The number of response snapshots Rill can keep on this Mac.",
            "Lowering this limit can remove older records. Export anything you need first."),
        .init(
            "history", "Keep response bodies in snapshots",
            "Includes response content in saved snapshots. A body can contain private data even when headers are masked.",
            "Leave this off if you only need a record of status and timing."),
        .init(
            "history", "Body per snapshot",
            "The maximum amount of response body data to keep for one snapshot.",
            "Use a small limit for large responses. Total body storage also limits all snapshots together."
        ),
        .init(
            "cookies", "Current request",
            "Filters cookies to those matching the selected request’s address before redirects or scripts.",
            "Select the request you want to check, then compare this view with All cookies.",
            aliases: ["cookie scope", "domain", "path"]),
        .init(
            "cookies", "Show values",
            "Reveals the contents of stored cookies. Some cookies can grant access to an account.",
            "Keep values hidden when sharing your screen. You can still search by domain or name."),
    ]
}
