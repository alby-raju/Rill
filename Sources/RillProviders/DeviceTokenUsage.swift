import Foundation
import FoundationModels
import RillCore
import RillIntelligence

/// Each model call has its own context. Only numeric counts leave the generation loop.
public struct DeviceTokenUsage: Sendable, Equatable {
    public enum Purpose: Sendable { case intent, answer, edit, draft }
    public typealias Observer = @MainActor @Sendable (DeviceTokenUsage) -> Void

    public let purpose: Purpose
    public let capacity: Int
    public let used: Int
    public let input: Int?
    public let complete: Bool

    #if DEBUG
        package static let settingsFixture = Self(
            purpose: .intent, capacity: 8192, used: 383, input: 354, complete: true)
    #endif

    @available(macOS 26.0, *)
    static func collect<T: Generable>(
        _ stream: LanguageModelSession.ResponseStream<T>, session: LanguageModelSession,
        purpose: Purpose, observer: Observer?
    ) async throws -> T {
        #if compiler(>=6.4)
            if #available(macOS 27.0, *), let observer {
                let capacity = SystemLanguageModel.default.contextSize
                func publish(_ usage: LanguageModelSession.Usage, complete: Bool) async {
                    guard !Task.isCancelled, capacity > 0 else { return }
                    await observer(
                        .init(
                            purpose: purpose, capacity: capacity, used: usage.totalTokenCount,
                            input: usage.input.totalTokenCount, complete: complete))
                }
                var previous = 0
                for try await snapshot in stream {
                    try Task.checkCancellation()
                    // Every snapshot is cumulative, including the input and generated schema.
                    if snapshot.usage.totalTokenCount != previous {
                        previous = snapshot.usage.totalTokenCount
                        await publish(snapshot.usage, complete: false)
                    }
                }
                let response = try await stream.collect()
                try Task.checkCancellation()
                await publish(response.usage, complete: true)
                return response.content
            }
        #endif
        let response = try await stream.collect()
        #if compiler(>=6.3)
            if #available(macOS 26.4, *), let observer,
                let count = try? await SystemLanguageModel.default.tokenCount(
                    for: session.transcript),
                !Task.isCancelled
            {
                await observer(
                    .init(
                        purpose: purpose, capacity: SystemLanguageModel.default.contextSize,
                        used: count, input: nil, complete: true))
            }
        #endif
        try Task.checkCancellation()
        return response.content
    }
}
