import Foundation

extension GraphQLToken {
    /// Block indentation and different legal escapes can denote the same argument.
    /// Keep original tokens for the formatter and compare decoded UTF-8 during merge.
    static func stringValue(_ text: String) -> String? {
        if text.hasPrefix("\"\"\"") {
            let value = String(text.dropFirst(3).dropLast(3))
                .replacingOccurrences(of: "\\\"\"\"", with: "\"\"\"")
                .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(
                    of: "\r", with: "\n")
            let lines = value.components(separatedBy: "\n")
            func indent(_ line: String) -> Int { line.prefix { $0 == " " || $0 == "\t" }.count }
            func nonempty(_ line: String) -> Bool { indent(line) != line.count }
            let common = lines.dropFirst().filter(nonempty).map(indent).min() ?? 0
            guard let start = lines.firstIndex(where: nonempty),
                let end = lines.lastIndex(where: nonempty)
            else { return "" }
            return (start...end).map { String(lines[$0].dropFirst($0 == 0 ? 0 : common)) }.joined(
                separator: "\n")
        }
        let bytes = Array(text.utf8)
        var normalized = Data()
        var i = 0
        while i < bytes.count {
            if bytes[i] == 92 && i + 1 < bytes.count {
                if bytes[i + 1] == 117 && i + 2 < bytes.count && bytes[i + 2] == 123 {
                    let start = i + 3
                    i = start
                    while i < bytes.count && i - start < 6 && bytes[i] != 125 { i += 1 }
                    guard i < bytes.count, bytes[i] == 125, i > start,
                        bytes[start..<i].allSatisfy({
                            (48...57).contains($0) || (65...70).contains($0)
                                || (97...102).contains($0)
                        }),
                        let number = UInt32(
                            String(decoding: bytes[start..<i], as: UTF8.self), radix: 16),
                        let scalar = Unicode.Scalar(number),
                        let encoded = try? JSONEncoder().encode(String(scalar))
                    else { return nil }
                    normalized.append(contentsOf: encoded.dropFirst().dropLast())
                    i += 1
                } else {
                    normalized.append(bytes[i])
                    normalized.append(bytes[i + 1])
                    i += 2
                }
            } else {
                if bytes[i] == 9 {
                    normalized.append(contentsOf: [92, 116])
                } else {
                    normalized.append(bytes[i])
                }
                i += 1
            }
        }
        return try? JSONDecoder().decode(String.self, from: normalized)
    }
}
