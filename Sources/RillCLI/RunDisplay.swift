import Darwin
import Foundation
import RillCore

/// An append-only transcript plus a single replaceable line on capable terminals.
/// Use stderr for live events. Structured stdout is reserved for the final result.
private actor RunDisplay {
    private let labels: [UUID: (String, String)]
    private let planned: Int
    private let iterations: Int
    private let retryLimit: Int
    private let color: Bool
    private let interactive: Bool
    private let linear: Bool
    private var lastIteration = 0
    private var passed = 0, failed = 0, skipped = 0, attempts = 0
    private var pending = false
    private let width: Int

    init(requests: [RequestDraft], configuration: RunConfiguration, color: Bool, linear: Bool) {
        labels = Dictionary(
            requests.map { request in
                (
                    request.id,
                    (
                        RunConsole.label(request.method.rawValue, limit: 10),
                        RunConsole.label(
                            request.name.isEmpty ? "Untitled" : request.name, limit: 48)
                    )
                )
            }, uniquingKeysWith: { first, _ in first })
        planned = requests.count * configuration.iterations
        iterations = configuration.iterations
        retryLimit = configuration.retries
        self.color = color
        self.linear = linear
        var size = winsize()
        let tty = isatty(STDERR_FILENO) == 1
        width =
            tty && ioctl(STDERR_FILENO, TIOCGWINSZ, &size) == 0 && size.ws_col > 0
            ? Int(size.ws_col) : 96
        interactive =
            tty && color && width >= 72 && ProcessInfo.processInfo.environment["TERM"] != "dumb"
    }

    private func paint(_ value: String, _ code: Int) -> String {
        RequestTerminalColor.paint(value, code: code, enabled: color)
    }

    private func write(_ text: String) {
        try? FileHandle.standardError.write(contentsOf: Data(text.utf8))
    }

    private func meter(styled: Bool = true) -> String {
        let count = passed + failed + skipped
        let totals =
            "\(passed) passed · \(failed) failed" + (skipped > 0 ? " · \(skipped) skipped" : "")
        guard linear && planned > 0 else { return "\(count) visits · " + totals }
        let filled = min(12, 12 * count / planned)
        let complete = String(repeating: "━", count: filled)
        let bar =
            (styled ? paint(complete, 36) : complete)
            + String(repeating: "─", count: 12 - filled)
        return "\(bar)  \(count)/\(planned) · " + totals
    }

    func show(_ event: RunActivity) {
        let (method, name) = labels[event.requestID] ?? ("HTTP", "Request")
        let retry = event.attempt > 1 ? " · retry \(event.attempt-1)" : ""
        if lastIteration != event.iteration {
            lastIteration = event.iteration
            let plan = linear ? "\(planned) planned" : "\(planned) base steps · branching enabled"
            write(
                "\n  " + paint("RILL", 36)
                    + "   Iteration \(event.iteration)/\(iterations)  ·  \(plan)\n")
            write("  " + String(repeating: "─", count: min(76, max(12, width - 3))) + "\n")
        }
        guard let state = event.state else {
            if event.attempt > 1 { failed = max(0, failed - 1) }
            let head = paint("RUN", 36) + "  \(method) "
            let short = RunConsole.label(
                name, limit: interactive ? max(10, min(32, width - 58 - retry.count)) : 44)
            let message = "  \(head)\(short)\(retry)"
            let text = message + "    " + meter()
            // Erase only a single line when its plain-text width is predictable.
            let plain = "  RUN  \(method) \(short)\(retry)    " + meter(styled: false)
            pending =
                interactive && plain.count < width
                && short.unicodeScalars.allSatisfy { $0.isASCII || $0 == "…" }
            write(text + (pending ? "" : "\n"))
            return
        }
        if pending {
            write("\r\u{1B}[2K")
            pending = false
        }
        attempts += 1
        let badge: String
        switch state {
        case .passed:
            passed += 1
            badge = paint("✓ PASS", 32)
        case .failed:
            failed += 1
            badge = paint("✗ FAIL", 31)
        case .skipped:
            skipped += 1
            badge = paint("– SKIP", 33)
        case .cancelled: badge = paint("CANCEL", 33)
        case .notRun: return
        }
        let methodColor =
            switch method {
            case "GET", "HEAD": 36
            case "POST": 35
            case "PATCH", "PUT": 33
            case "DELETE": 31
            default: 34
            }
        let number = String(format: "%02d", attempts)
        let status =
            event.status.map { "HTTP \($0)" } ?? (state == .skipped ? "skipped" : "no response")
        let timing = String(
            format: "%.1f ms", locale: Locale(identifier: "en_US_POSIX"), event.duration * 1000)
        let checks =
            event.checks > 0
            ? "  "
                + paint(
                    "\(event.checks-event.failedChecks)/\(event.checks) checks",
                    event.failedChecks > 0 ? 31 : 32) : ""
        let heading = "  \(number)  \(badge)  \(paint(method,methodColor))  "
        let detail = "\(status)  \(timing)\(checks)"
        let room = min(38, width - 49 - method.count - number.count - retry.count)
        if room >= 14 && name.utf8.allSatisfy({ $0 < 128 }) {
            let label = RunConsole.label(name, limit: room).padding(
                toLength: room, withPad: " ", startingAt: 0)
            write(heading + label + retry + "  " + detail + "\n")
        } else {
            write(heading + name + retry + "\n      " + detail + "\n")
        }
        if linear && planned > 0 && passed + failed + skipped == planned
            && (state != .failed || event.attempt > retryLimit)
        {
            write("  " + meter() + "\n")
        }
    }
}

extension Arguments {
    func activity(_ requests: [RequestDraft], _ config: RunConfiguration, branching: Bool? = nil)
        -> CollectionRunner.Activity?
    {
        guard liveProgress else { return nil }
        let display = RunDisplay(
            requests: requests, configuration: config, color: color,
            linear: !(branching ?? requests.contains { $0.postHook != nil }))
        return { event in await display.show(event) }
    }
}
