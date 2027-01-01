import Foundation

extension ReviewedMocks {
    /// Redirecting an existing request changes who can receive its inputs. Inspect
    /// the fully expanded request offline, without a Keychain or process resolver.
    /// Callers must still bind the active listener and confirm the destination.
    package static func validateRequest(_ draft: RequestDraft, environment: Environment?) throws {
        try ReviewedInput.validatePublicRequest(draft, environment: environment)
    }
}

extension ReviewedInput {
    /// Shared by mock redirects and credential-free requests from a local API spec.
    package static func validatePublicRequest(_ draft: RequestDraft, environment: Environment?)
        throws
    {
        guard draft.auth == .none, draft.authProfileID == nil,
            draft.inheritsCollectionAuth != true, draft.credential.isEmpty,
            draft.tlsProfileID == nil, draft.extractions?.isEmpty != false,
            AgentCapabilityCatalog.supportsReview(draft), OAuthAuthorization.current == nil
        else { throw ReviewedSessionError.unsupported }

        do {
            let request = try RequestEngine.prepare(draft, environment: environment, secrets: nil)
            guard !ReviewedInput.hasCredentials(draft, prepared: request, environment: environment)
            else { throw ReviewedSessionError.unsupported }
            if let bytes = request.httpBody, !bytes.isEmpty {
                let media = request.value(forHTTPHeaderField: "Content-Type")?
                    .split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased()
                try ReviewedInput.validatePublicBody(bytes, mediaType: media ?? "")
            }
        } catch is CancellationError { throw CancellationError() } catch {
            throw ReviewedSessionError.unsupported
        }
    }
}
