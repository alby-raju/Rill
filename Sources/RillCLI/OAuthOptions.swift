import Foundation
import RillCore

enum OAuthOptions {
    static let inputNames = ["oauth-ca-cert"]
    static let values: Set<String> = [
        "oauth-endpoint", "oauth-origin", "oauth-client-id", "oauth-client-secret-name",
        "oauth-client-auth", "oauth-scope", "oauth-ca-cert",
    ]

    private static func method(_ args: Arguments) throws -> OAuthClientAuthentication {
        switch args.value("oauth-client-auth") ?? "basic" {
        case "basic": return .basic
        case "body": return .body
        default: throw CLIError.usage("Use --oauth-client-auth basic or body.")
        }
    }

    static func tokenTrust(_ args: Arguments) throws -> FileTLSConfiguration? {
        guard let path = args.value("oauth-ca-cert") else { return nil }
        guard !path.isEmpty else { throw CLIError.usage("Supply a file with --oauth-ca-cert.") }
        if !args.flags.isDisjoint(with: ["dry-run", "offline"]) { return nil }
        do {
            let data = try BoundedFileInput.read(URL(fileURLWithPath: path), limit: 1024 * 1024)
            return try FileTLSConfiguration(caCertificates: data)
        } catch is CancellationError { throw CancellationError() } catch {
            throw CLIError.usage(
                "Invalid --oauth-ca-cert. Supply a PEM or DER CA bundle up to 1 MiB.")
        }
    }

    static func storedConfiguration(_ args: Arguments) throws -> OAuthConfiguration {
        var config = OAuthConfiguration()
        config.tokenEndpoint = try args.required("endpoint")
        config.clientID = try args.required("client-id")
        config.clientSecretName = try args.required("client-secret-name")
        config.clientAuthentication = try method(args)
        config.scope = args.value("scope") ?? ""
        let name = try args.required("save-secret")
        guard name != config.clientSecretName else {
            throw CLIError.usage("Choose a token name distinct from the client secret.")
        }
        do {
            try NamedSecretResolver.validateName(name)
            try NamedSecretResolver.validateName(config.clientSecretName)
        } catch { throw CLIError.usage("Use valid named-secret references.") }
        return config
    }

    static func withAuthorization(_ args: Arguments, perform: @Sendable () async throws -> Void)
        async throws
    {
        if args.command == "oauth-client" {
            // Validate the command before opening the workspace or consulting Keychain.
            _ = try storedConfiguration(args)
            return try await perform()
        }
        guard args.command != "help", !values.isDisjoint(with: args.values.keys) else {
            return try await perform()
        }
        guard ["request", "run"].contains(args.command),
            args.flags.isDisjoint(with: [
                "insecure", "allow-insecure", "session-save-auth", "raw-preview",
            ]),
            Set(["auth-profile", "session", "session-key-file", "session-save-header", "save-test"])
                .isDisjoint(with: args.values.keys)
        else {
            throw CLIError.usage(
                "Use inline OAuth with request or run, verified HTTPS and no saved authentication, persistent session, raw preview or --save-test."
            )
        }
        var config = OAuthConfiguration()
        config.tokenEndpoint = try args.required("oauth-endpoint")
        config.clientID = try args.required("oauth-client-id")
        config.clientSecretName = try args.required("oauth-client-secret-name")
        config.clientAuthentication = try method(args)
        config.scope = args.value("oauth-scope") ?? ""
        let origin = try args.required("oauth-origin")
        let trust = try tokenTrust(args)
        let authorization: OAuthAuthorization
        do {
            let key = try NamedSecretResolver.environmentKey(for: config.clientSecretName)
            let secret: String?
            if args.flags.isDisjoint(with: ["offline", "dry-run"]) {
                // Keep client credentials out of the native file runner's RILL_SECRET_ namespace.
                let provider = "RILL_OAUTH_SECRET_" + key.dropFirst("RILL_SECRET_".count)
                guard let value = ProcessInfo.processInfo.environment[provider], !value.isEmpty
                else {
                    throw CLIError.usage("Missing or empty RILL_OAUTH_SECRET_ client credential.")
                }
                secret = value
            } else {
                secret = nil
            }
            authorization = try OAuthAuthorization(
                configuration: config, origin: origin, secret: secret, tokenTrust: trust)
        } catch let error as CLIError { throw error } catch {
            throw CLIError.usage(
                "Check the HTTPS --oauth-endpoint, exact HTTPS --oauth-origin, client ID and named credential."
            )
        }
        do {
            try await OAuthAuthorization.$current.withValue(authorization) {
                try await perform()
            }
        } catch is OAuthAuthorization.Failure {
            throw CLIError.usage(
                "OAuth requires the exact verified HTTPS API origin without a Host override or other authentication."
            )
        }
    }
}
