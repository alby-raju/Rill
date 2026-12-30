import Foundation
import Network
import Security

/// A closed vocabulary safe for ordinary reports. Never interpolate an underlying error,
/// peer name, URL, certificate, file path or credential into these diagnostics.
public enum TLSFailure: String, Error, Codable, Sendable {
    case serverTrust, oauthServerTrust, hostnameMismatch, certificateDate, certificateNotYetValid
    case clientCertificateRequired, clientCertificateRejected, identityUnavailable
    case configuration, handshake

    public var message: String {
        let guidance: String
        switch self {
        case .serverTrust:
            guidance =
                "Server certificate verification failed. Check the host and certificate chain. For a private issuer, use --ca-cert FILE with request or run, or a trusted --tls profile for saved requests."
        case .oauthServerTrust:
            guidance =
                "OAuth token server certificate verification failed. Check its hostname and certificate chain. For a private issuer, supply --oauth-ca-cert FILE for the token endpoint."
        case .hostnameMismatch:
            guidance =
                "The server certificate does not cover the requested hostname. Use a matching DNS name or have the certificate reissued."
        case .certificateDate:
            guidance =
                "A server certificate is expired or outside its validity period. Check the clock and renew expired certificates in the chain."
        case .certificateNotYetValid:
            guidance =
                "A server certificate is not yet valid. Check the clock and the certificate start date."
        case .clientCertificateRequired:
            guidance =
                "The server requested a client certificate. Check --ssl-client-origin and the PEM or PKCS#12 identity, or select a saved TLS profile with a client identity."
        case .clientCertificateRejected:
            guidance =
                "The server rejected the client certificate. Check the client identity, its validity and the intermediate chain accepted by the server."
        case .identityUnavailable:
            guidance =
                "The client identity is unavailable. Check the exact HTTPS origin, certificate and key, or the saved profile's Keychain access."
        case .configuration:
            guidance =
                "Check the TLS profile, trusted CA bundle and client identity settings."
        case .handshake:
            guidance =
                "The TLS handshake failed. Check the HTTPS port, TLS versions and server requirements for client certificates."
        }
        return "TLS [\(rawValue)] " + guidance
    }

    public static func classify(_ error: Error) -> TLSFailure? {
        if let failure = error as? TLSFailure { return failure }
        if let error = error as? TLSError {
            return error == .unavailableIdentity ? .identityUnavailable : .configuration
        }
        if let error = error as? FileTLSError {
            switch error {
            case .invalidOrigin, .invalidIdentity: return .identityUnavailable
            default: return .configuration
            }
        }
        if case NWError.tls(let status) = error {
            return certificateFailure(status) ?? .handshake
        }
        guard let urlError = error as? URLError else { return nil }
        switch urlError.code {
        case .clientCertificateRequired: return .clientCertificateRequired
        case .clientCertificateRejected: return .clientCertificateRejected
        case .serverCertificateHasBadDate: return .certificateDate
        case .serverCertificateNotYetValid: return .certificateNotYetValid
        case .serverCertificateHasUnknownRoot: return .serverTrust
        case .serverCertificateUntrusted, .secureConnectionFailed:
            // Custom trust keeps only the typed reason. System errors may carry an
            // OSStatus underneath CFNetwork. Do not guess from localized descriptions.
            var underlying = urlError.userInfo[NSUnderlyingErrorKey] as? Error
            for _ in 0..<3 {
                guard let error = underlying else { break }
                if let failure = error as? TLSFailure { return failure }
                let ns = error as NSError
                if ns.domain == NSOSStatusErrorDomain, let code = OSStatus(exactly: ns.code),
                    let failure = serverFailure(code)
                {
                    return failure
                }
                underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error
            }
            return urlError.code == .secureConnectionFailed ? .handshake : .serverTrust
        default: return nil
        }
    }

    /// Network.framework reports both local trust failures and alerts from the peer.
    /// Only explicit certificate alerts tell us whether the service required
    /// or rejected an identity.
    static func certificateFailure(_ status: OSStatus) -> TLSFailure? {
        switch status {
        case errSSLCertificateRequired: .clientCertificateRequired
        case errSSLPeerBadCert, errSSLPeerUnsupportedCert, errSSLPeerCertRevoked,
            errSSLPeerCertExpired, errSSLPeerCertUnknown, errSSLPeerUnknownCA:
            .clientCertificateRejected
        default: serverFailure(status)
        }
    }

    static func serverFailure(_ status: OSStatus) -> TLSFailure? {
        switch status {
        case errSecHostNameMismatch, errSSLHostNameMismatch: .hostnameMismatch
        case errSecCertificateExpired, errSSLCertExpired: .certificateDate
        case errSecCertificateNotValidYet, errSSLCertNotYetValid: .certificateNotYetValid
        case errSecNotTrusted, errSSLUnknownRootCert, errSSLNoRootCert, errSSLXCertChainInvalid:
            .serverTrust
        default: nil
        }
    }
}
