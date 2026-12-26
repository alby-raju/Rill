import Foundation

extension CommandWords {
    /// Decode a single Bash ANSI-C quoted word locally, including UTF-8 byte
    /// escapes used by copy-as-cURL. No interpolation or process invocation.
    static func ansiQuote(_ text: [Character], index: inout Int) throws -> String {
        var bytes: [UInt8] = []
        index += 2
        func number(radix: Int, limit: Int) throws -> UInt32 {
            var value: UInt32 = 0
            var count = 0
            while index < text.count, count < limit, text[index].isASCII,
                let digit = text[index].hexDigitValue, digit < radix
            {
                value = value * UInt32(radix) + UInt32(digit)
                index += 1
                count += 1
            }
            guard count > 0 else { throw CommandError.syntax }
            return value
        }
        while index < text.count {
            let ch = text[index]
            if ch == "'" {
                guard !bytes.contains(0), let value = String(bytes: bytes, encoding: .utf8) else {
                    throw CommandError.unsupported("NUL or non-UTF-8 quoted bytes")
                }
                return value
            }
            index += 1
            if ch != "\\" {
                bytes += String(ch).utf8
                continue
            }
            guard index < text.count else { throw CommandError.syntax }
            let key = text[index]
            index += 1
            switch key {
            case "a": bytes.append(7)
            case "b": bytes.append(8)
            case "e", "E": bytes.append(27)
            case "f": bytes.append(12)
            case "n": bytes.append(10)
            case "r": bytes.append(13)
            case "t": bytes.append(9)
            case "v": bytes.append(11)
            case "\\", "'", "\"", "?": bytes += String(key).utf8
            case "x": bytes.append(UInt8(try number(radix: 16, limit: 2)))
            case "u", "U":
                guard let scalar = Unicode.Scalar(try number(radix: 16, limit: key == "u" ? 4 : 8))
                else {
                    throw CommandError.syntax
                }
                bytes += String(scalar).utf8
            case "0"..."7":
                index -= 1
                let value = try number(radix: 8, limit: 3)
                guard value <= 255 else { throw CommandError.syntax }
                bytes.append(UInt8(value))
            case "c":
                guard index < text.count, let ascii = text[index].asciiValue else {
                    throw CommandError.syntax
                }
                bytes.append(ascii == 63 ? 127 : ascii & 31)
                index += 1
            default:
                bytes.append(92)
                bytes += String(key).utf8
            }
        }
        throw CommandError.syntax
    }
}
