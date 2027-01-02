import Darwin
import Foundation
import Synchronization

public enum ProcessRunError: LocalizedError {
    case configuration, timeout, limit
    public var errorDescription: String? {
        switch self {
        case .configuration: "Invalid native process configuration."
        case .timeout: "The native operation exceeded its deadline."
        case .limit: "The native operation exceeded its bounded output limit."
        }
    }
}
public struct ProcessRunResult: Sendable {
    public let status: Int32
    public let output: Data
    public let diagnostics: Data
}
private final class ProcessRunControl: Sendable {
    private struct State: Sendable {
        var process: Process?
        var failure: Error?
    }
    private let control = Mutex(State())
    func start(_ process: Process) throws {
        try control.withLock { state in
            if let failure = state.failure { throw failure }
            try process.run()
            state.process = process
        }
    }
    func checkCancellation() throws {
        if let failure = control.withLock({ $0.failure }) { throw failure }
    }
    func cancel(_ error: Error) {
        let process: Process? = control.withLock { state in
            guard state.failure == nil else { return nil }
            state.failure = error
            return state.process
        }
        guard let process, process.isRunning else { return }
        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
            if process.isRunning { _ = Darwin.kill(process.processIdentifier, SIGKILL) }
        }
    }
}

/// A descendant may hold any child pipe open after the direct child exits.
/// One worker owns the parent ends and checks cancellation even without I/O.
private struct ProcessPipes {
    let input = Pipe(), output = Pipe(), diagnostics = Pipe()
    let outputLimit: Int, diagnosticsLimit: Int

    func exchange(_ data: Data, control: ProcessRunControl) throws -> (Data, Data) {
        let handles = [
            input.fileHandleForWriting, output.fileHandleForReading,
            diagnostics.fileHandleForReading,
        ]
        defer { for handle in handles { try? handle.close() } }
        var descriptors = try handles.enumerated().map { index, handle in
            let fd = handle.fileDescriptor
            let flags = fcntl(fd, F_GETFL)
            guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0,
                index != 0 || fcntl(fd, F_SETNOSIGPIPE, 1) == 0
            else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            return pollfd(fd: fd, events: Int16(index == 0 ? POLLOUT : POLLIN), revents: 0)
        }
        func finish(_ index: Int) {
            descriptors[index].fd = -1
            try? handles[index].close()
        }
        var offset = 0
        if data.isEmpty { finish(0) }
        var buffers = [Data(), Data()]
        let limits = [outputLimit, diagnosticsLimit]
        var chunk = [UInt8](repeating: 0, count: 65536)
        while descriptors.contains(where: { $0.fd >= 0 }) {
            try control.checkCancellation()
            let count = nfds_t(descriptors.count)
            guard Darwin.poll(&descriptors, count, 50) >= 0 else {
                if errno == EINTR { continue }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            for index in descriptors.indices where descriptors[index].revents != 0 {
                let fd = descriptors[index].fd
                let transferred: Int
                if index == 0 {
                    transferred = data.withUnsafeBytes { bytes in
                        Darwin.write(
                            fd, bytes.baseAddress!.advanced(by: offset), data.count - offset)
                    }
                } else {
                    transferred = Darwin.read(fd, &chunk, chunk.count)
                }
                if transferred < 0 {
                    if errno == EINTR || errno == EAGAIN { continue }
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                if transferred == 0 {
                    finish(index)
                } else if index == 0 {
                    offset += transferred
                    if offset == data.count { finish(index) }
                } else {
                    let stream = index - 1
                    guard transferred <= limits[stream] - buffers[stream].count else {
                        throw ProcessRunError.limit
                    }
                    buffers[stream].append(chunk, count: transferred)
                }
            }
        }
        return (buffers[0], buffers[1])
    }
}
/// Explicit executable/argv only. No shell, inherited credentials, stdin scripts or hidden PATH lookup.
public enum BoundedProcess {
    public static func run(
        executable: URL, arguments: [String], directory: URL? = nil, input: Data = Data(),
        timeout: Double = 10,
        outputLimit: Int = 1024 * 1024, diagnosticsLimit: Int = 65536,
        environment: [String: String] = [:]
    ) async throws -> ProcessRunResult {
        guard executable.isFileURL, arguments.count <= 512,
            arguments.reduce(0, { $0 + $1.utf8.count }) <= 1024 * 1024,
            !arguments.contains(where: { $0.contains("\0") }), input.count <= 16 * 1024 * 1024,
            timeout.isFinite, (0.1...300).contains(timeout),
            (0...(32 * 1024 * 1024)).contains(outputLimit),
            (0...(1024 * 1024)).contains(diagnosticsLimit)
        else { throw ProcessRunError.configuration }
        try Task.checkCancellation()
        let control = ProcessRunControl()
        let timer = Task {
            do {
                try await Task.sleep(for: .seconds(timeout))
                control.cancel(ProcessRunError.timeout)
            } catch {}
        }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global().async {
                    continuation.resume(
                        with: Result {
                            try execute(
                                control, executable: executable, arguments: arguments,
                                directory: directory, input: input, environment: environment,
                                pipes: ProcessPipes(
                                    outputLimit: outputLimit, diagnosticsLimit: diagnosticsLimit))
                        })
                }
            }
        } onCancel: {
            control.cancel(CancellationError())
        }
    }
    private static func execute(
        _ control: ProcessRunControl, executable: URL, arguments: [String], directory: URL?,
        input: Data, environment: [String: String], pipes: ProcessPipes
    ) throws -> ProcessRunResult {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = environment
        process.standardInput = pipes.input
        process.standardOutput = pipes.output
        process.standardError = pipes.diagnostics
        try control.start(process)
        let streams: (Data, Data)
        do {
            streams = try pipes.exchange(input, control: control)
        } catch {
            control.cancel(error)
            process.waitUntilExit()
            try control.checkCancellation()
            throw error
        }
        process.waitUntilExit()
        try control.checkCancellation()
        return ProcessRunResult(
            status: process.terminationStatus, output: streams.0, diagnostics: streams.1)
    }

}
