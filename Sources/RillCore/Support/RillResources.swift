import Foundation

/// Relocatable app/SwiftPM resource lookup without the generated accessor's fatal fallback.
public enum RillResources {
    public static func url(
        forResource name: String, withExtension ext: String? = nil, bundle: Bundle = .main
    ) -> URL? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        func valid(_ part: String) -> Bool {
            !part.isEmpty && part.unicodeScalars.allSatisfy(allowed.contains)
        }
        guard valid(name), ext.map(valid) ?? true else { return nil }
        if let direct = bundle.url(forResource: name, withExtension: ext) { return direct }
        let filename = name + (ext.map { "." + $0 } ?? "")
        let roots = [
            bundle.resourceURL, bundle.bundleURL, bundle.executableURL?.deletingLastPathComponent(),
        ]
        .compactMap { $0 }
        for root in roots {
            let resourceBundle = root.appendingPathComponent("Rill_Rill.bundle", isDirectory: true)
            for directory in [
                resourceBundle, resourceBundle.appendingPathComponent("Contents/Resources"),
            ] {
                let candidate = directory.appendingPathComponent(filename)
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(
                    atPath: candidate.path, isDirectory: &isDirectory), !isDirectory.boolValue
                {
                    return candidate
                }
            }
        }
        return nil
    }
}
