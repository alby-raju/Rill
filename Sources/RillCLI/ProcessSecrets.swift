import Foundation
import RillCore

extension Arguments {
    /// Explicit names only. Neither preflight nor planning reads the process value.
    func secretBindings(readValues: Bool) throws -> [String: String] {
        let rows = values["secret-env"] ?? []
        guard !rows.isEmpty else { return [:] }
        let overrides = try variableOverrides()
        var result: [String: String] = [:]
        var remaining = 4 * 1024 * 1024
        for row in rows {
            let parts = row.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, ResponseRules.validVariable(String(parts[0])),
                (1...128).contains(parts[1].utf8.count),
                parts[1].utf8.allSatisfy({
                    (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
                        || $0 == 95
                }),
                parts[1].first?.isNumber == false, result[String(parts[0])] == nil,
                overrides[String(parts[0])] == nil
            else {
                throw CLIError.usage(
                    "Use --secret-env VARIABLE=ENV_NAME once per key, without a conflicting --env-var."
                )
            }
            let key = String(parts[0])
            if readValues {
                guard let secret = ProcessInfo.processInfo.environment[String(parts[1])],
                    !secret.isEmpty, secret.utf8.count <= min(1024 * 1024, remaining)
                else {
                    throw CLIError.usage(
                        "Missing, empty or oversized --secret-env input. Check process variables. No requests sent."
                    )
                }
                remaining -= secret.utf8.count
                result[key] = secret
            } else {
                result[key] = "deferred"
            }
        }
        return result
    }
}
