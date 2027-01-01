import CryptoKit
import Foundation
import RillCore

/// Consent stays on this Mac. A request, profile, workspace or origin change
/// must not inherit approval from the previous selection.
struct LocalTLSConsent {
    let directory: URL
    let preferences: UserDefaults

    private func key(_ request: RequestDraft) -> String {
        "tlsConsent." + request.id.uuidString
    }

    private func digest(_ request: RequestDraft, _ origin: String) -> Data? {
        guard let id = request.tlsProfileID else { return nil }
        let scope = directory.path + "|" + id.uuidString + "|" + origin.lowercased()
        return Data(SHA256.hash(data: Data(scope.utf8)))
    }

    func matches(_ request: RequestDraft, origin: String) -> Bool {
        guard let digest = digest(request, origin) else { return false }
        return preferences.data(forKey: key(request)) == digest
    }

    func replace(_ request: RequestDraft, origin: String? = nil) {
        if let origin, let digest = digest(request, origin) {
            preferences.set(digest, forKey: key(request))
        } else {
            preferences.removeObject(forKey: key(request))
        }
    }
}
