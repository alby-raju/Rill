import Foundation
import FoundationModels
import RillIntelligence

/// Constrains model output to the advertised choices and enforces the retry budget.
/// The calling selection policy remains responsible for interpreting the choice.
@available(macOS 26.0, *)
struct DeviceGeneration {
    let input: ModelInput
    let usage: DeviceTokenUsage.Observer?

    func choose(
        _ field: String, from choices: [String], instructions: String,
        prompt: String, initial: Bool = false, purpose: DeviceTokenUsage.Purpose = .intent
    ) async throws -> String {
        guard !choices.isEmpty else { throw ProposalFailure.disabled }
        var fields: [DynamicGenerationSchema.Property] = []
        // The model first expresses the goal in its own words, before committing
        // to an ID. Only the constrained field can be returned to the host.
        if initial && input.observations.isEmpty {
            let goal: String
            if let item = input.requestAndCollection?.request
                ?? (input.mentions.count == 1 ? input.mentions.first : nil)
            {
                goal =
                    "Restate the latest goal involving this saved " + item.kind.rawValue
                    + ". Preserve quantities and concurrency if requested. Distinguish a question from an action."
            } else {
                goal = "Restate the latest goal as a brief instruction in the API client."
            }
            fields.append(
                .init(
                    name: "task",
                    description: goal,
                    schema: .init(type: String.self)))
        }
        fields.append(.init(name: field, schema: .init(name: "Choice", anyOf: choices)))
        let schema = try GenerationSchema(
            root: DynamicGenerationSchema(name: "Task", properties: fields), dependencies: [])
        do {
            let content = try await structured(
                instructions, prompt, schema: schema, purpose: purpose, initial: initial)
            if let choice = try? content.value(String.self, forProperty: field) {
                guard choices.contains(choice) else { throw ProposalFailure.response }
                return choice
            }
        } catch {
            guard Self.incompleteChoice(error) else { throw error }
        }
        // If the optional restatement consumed its budget, ask once for
        // the ID alone. Refusals never enter this path. The same menu,
        // permission checks and turn deadline apply to the smaller schema.
        guard fields.count > 1 else { throw ProposalFailure.response }
        return try await choose(
            field, from: choices, instructions: instructions, prompt: prompt, purpose: purpose)
    }

    static func incompleteChoice(_ error: Error) -> Bool {
        #if compiler(>=6.4)
            if #available(macOS 27.0, *), error is GeneratedContent.ParsingError { return true }
        #endif
        if case LanguageModelSession.GenerationError.decodingFailure = error { return true }
        return false
    }

    func generate<T: Generable>(
        _ instructions: String, _ prompt: String,
        purpose: DeviceTokenUsage.Purpose = .intent, initial: Bool = false
    ) async throws -> T {
        let result = try await structured(
            instructions, prompt, schema: T.generationSchema, purpose: purpose, initial: initial)
        return try T(result)
    }

    private func structured(
        _ instructions: String, _ prompt: String, schema: GenerationSchema,
        purpose: DeviceTokenUsage.Purpose, initial: Bool = false
    ) async throws -> GeneratedContent {
        try Task.checkCancellation()
        let session = LanguageModelSession(model: .default, instructions: instructions)
        #if compiler(>=6.4)
            let options = GenerationOptions(
                samplingMode: .greedy, maximumResponseTokens: initial ? 96 : 512)
        #else
            let options = GenerationOptions(
                sampling: .greedy, maximumResponseTokens: initial ? 96 : 512)
        #endif
        if !initial { input.recordAdditionalCall(inputBytes: prompt.utf8.count) }
        return try await DeviceTokenUsage.collect(
            session.streamResponse(to: prompt, schema: schema, options: options),
            session: session, purpose: purpose, observer: usage)
    }
}
