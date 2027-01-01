import CoreFoundation
import Darwin
import Foundation
import RillCore
import Synchronization

/// Local, per-invocation confirmation. The caller supplies a complete, redacted review
/// and must revalidate the plan after confirmation, immediately before dispatch.
enum LocalRunConsent {
    private static let timeout = 60

    private static func readyTerminal() -> Bool {
        var input = stat()
        var output = stat()
        var mode = termios()
        guard isatty(STDIN_FILENO) == 1, isatty(STDERR_FILENO) == 1,
            fstat(STDIN_FILENO, &input) == 0, fstat(STDERR_FILENO, &output) == 0,
            input.st_rdev == output.st_rdev, tcgetattr(STDIN_FILENO, &mode) == 0,
            mode.c_lflag & tcflag_t(ICANON) != 0, tcflush(STDIN_FILENO, TCIFLUSH) == 0
        else { return false }
        return true

    }

    /// Never accept a file name from a project, tool argument or standard input pipe.
    static func chooseFile(_ message: String) async throws -> URL {
        let chosen = Mutex<URL?>(nil)
        let prompt =
            message + "\nEnter an absolute upload path (8 MiB maximum) or Return to cancel."
        let result = try await confirm(prompt) { pending in
            guard readyTerminal() else { return .failure(.unavailable) }
            do { try FileHandle.standardError.write(contentsOf: Data((prompt + "\n").utf8)) } catch
            { return .failure(.unavailable) }
            var inputState = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            while pending() {
                let ready = Darwin.poll(&inputState, 1, 100)
                if ready == 0 || (ready < 0 && errno == EINTR) { continue }
                guard ready == 1, inputState.revents == Int16(POLLIN) else {
                    return .failure(.unavailable)
                }
                var buffer = [UInt8](repeating: 0, count: 4096)
                let size = Darwin.read(STDIN_FILENO, &buffer, buffer.count)
                guard size > 1, buffer[size - 1] == 10,
                    let path = String(bytes: buffer.prefix(size - 1), encoding: .utf8),
                    path.hasPrefix("/"), !path.contains("\0")
                else { return .failure(.declined) }
                chosen.withLock { $0 = URL(fileURLWithPath: path) }
                return .success(())
            }
            return .failure(.timedOut)
        }
        guard case .success = result, let url = chosen.withLock({ $0 }) else {
            throw ReviewError.denied
        }
        return url
    }

    /// Only accept an answer from the terminal displaying this exact challenge.
    /// Standard output remains available for the JSON result.
    static func terminal(_ message: String) async throws -> Bool {
        let decision = try await confirm(message) { pending in
            guard readyTerminal() else { return .failure(.unavailable) }
            let phrase = "APPROVE \(Int.random(in: 100_000...999_999))"
            let prompt = """

                Rill · Review this run
                \(message)

                Type \(phrase) and press Return to run once. Anything else cancels.
                """
            do {
                try FileHandle.standardError.write(contentsOf: Data((prompt + "\n").utf8))
            } catch { return .failure(.unavailable) }

            var inputState = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            while pending() {
                let ready = Darwin.poll(&inputState, 1, 100)
                if ready == 0 || (ready < 0 && errno == EINTR) { continue }
                guard ready == 1, inputState.revents == Int16(POLLIN) else {
                    return .failure(.unavailable)
                }
                // Canonical input delivers a line. Reject partial, oversized or extra text.
                var buffer = [UInt8](repeating: 0, count: 64)
                let count = Darwin.read(STDIN_FILENO, &buffer, buffer.count)
                guard count > 0 && buffer.prefix(count).elementsEqual((phrase + "\n").utf8)
                else { return .failure(.declined) }
                return .success(())
            }
            return .failure(.timedOut)
        }
        if case .success = decision { return true }
        return false
    }

    /// Opt-in MCP fallback for clients without form elicitation. Never read the
    /// client's protocol stream or rely on an affirmative default button.
    static func macOS(_ action: ConfirmationAction, _ message: String) async throws {
        let decision = try await confirm(message) { pending in
            let fields: [CFString: Any] = [
                kCFUserNotificationAlertHeaderKey: "Rill · \(action.rawValue)",
                kCFUserNotificationAlertMessageKey:
                    "Cancel is the default. To proceed, check the box and choose \(action.button) within \(timeout) seconds.\n\n"
                    + message,
                kCFUserNotificationCheckBoxTitlesKey: [
                    "I agree to \(action.rawValue.lowercased())"
                ],
                kCFUserNotificationDefaultButtonTitleKey: "Cancel",
                kCFUserNotificationAlternateButtonTitleKey: action.button,
            ]
            var error: Int32 = 0
            guard
                let dialog = CFUserNotificationCreate(
                    nil, Double(timeout), CFOptionFlags(kCFUserNotificationCautionAlertLevel),
                    &error, fields as CFDictionary), error == 0
            else { return .failure(.unavailable) }

            while pending() {
                var response: CFOptionFlags = 0
                let status = CFUserNotificationReceiveResponse(dialog, 0.1, &response)
                if status == MACH_RCV_TIMED_OUT { continue }
                guard status == 0 else {
                    CFUserNotificationCancel(dialog)
                    return .failure(.unavailable)
                }
                guard response & 3 == kCFUserNotificationAlternateResponse else {
                    return .failure(.dismissed)
                }
                guard response & CFUserNotificationCheckBoxChecked(0) != 0 else {
                    return .failure(.declined)
                }
                return .success(())
            }
            CFUserNotificationCancel(dialog)
            return .failure(.timedOut)
        }
        try action.require(decision)
    }

    /// Keep blocking terminal and native calls off the cooperative executor.
    /// Reject control characters and oversized reviews. The user must see the entire plan.
    private static func confirm(
        _ message: String, ask: @escaping @Sendable (@Sendable () -> Bool) -> ConfirmationResult
    ) async throws -> ConfirmationResult {
        try Task.checkCancellation()
        guard (1...4096).contains(message.utf8.count),
            message.unicodeScalars.allSatisfy({ scalar in
                switch scalar.properties.generalCategory {
                case .control: scalar.value == 10
                case .format, .lineSeparator, .paragraphSeparator: false
                default: true
                }
            })
        else { return .failure(.unavailable) }
        let cancelled = Mutex(false)
        let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
        let decision: ConfirmationResult = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let pending: @Sendable () -> Bool = {
                        ContinuousClock.now < deadline && !cancelled.withLock { $0 }
                    }
                    let result = pending() ? ask(pending) : .failure(.timedOut)
                    continuation.resume(returning: pending() ? result : .failure(.timedOut))
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
        try Task.checkCancellation()
        return decision
    }
}

extension LocalRunConsent {
    /// CFUserNotification keeps the secret off stdin, the MCP form and the model's transcript.
    static func specSignIn(target: String, method: APISignIn, download: Bool) async throws
        -> APIAccessInput
    {
        let basic = method.kind == .basic
        let labels =
            basic
            ? ["Username", "Password"] : [method.kind == .apiKey ? "API key" : "Access token"]
        let result = Mutex<APIAccessInput?>(nil)
        let message =
            target + "\n" + method.title + "\n"
            + (download
                ? "For this spec download only."
                : "Reuse for matching requests in this API session. Approve each run separately, including grouped checks.")
        let decision = try await confirm(message) { pending in
            let fields: [CFString: Any] = [
                kCFUserNotificationAlertHeaderKey: "Rill · Sign in locally",
                kCFUserNotificationAlertMessageKey: message,
                kCFUserNotificationTextFieldTitlesKey: labels,
                kCFUserNotificationDefaultButtonTitleKey: "Cancel",
                kCFUserNotificationAlternateButtonTitleKey: "Sign in",
            ]
            var error: Int32 = 0
            let flags =
                CFOptionFlags(kCFUserNotificationCautionAlertLevel)
                | CFUserNotificationSecureTextField(basic ? 1 : 0)
            guard
                let dialog = CFUserNotificationCreate(
                    nil, Double(timeout), flags, &error, fields as CFDictionary), error == 0
            else { return .failure(.unavailable) }
            while pending() {
                var response: CFOptionFlags = 0
                let status = CFUserNotificationReceiveResponse(dialog, 0.1, &response)
                if status == MACH_RCV_TIMED_OUT { continue }
                guard status == 0, response & 3 == kCFUserNotificationAlternateResponse else {
                    CFUserNotificationCancel(dialog)
                    return .failure(.dismissed)
                }
                func field(_ index: CFIndex) -> String {
                    (CFUserNotificationGetResponseValue(
                        dialog, kCFUserNotificationTextFieldValuesKey, index) as String?) ?? ""
                }
                var input = APIAccessInput()
                input.username = basic ? field(0) : ""
                input.value = field(basic ? 1 : 0)
                result.withLock { $0 = input }
                return .success(())
            }
            CFUserNotificationCancel(dialog)
            return .failure(.timedOut)
        }
        try (download ? ConfirmationAction.downloadSpec : .request).require(decision)
        guard let input = result.withLock({ $0 }) else { throw ReviewError.denied }
        return input
    }
}
