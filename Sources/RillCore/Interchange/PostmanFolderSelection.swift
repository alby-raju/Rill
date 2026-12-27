import Foundation

public enum PostmanFolderSelectionError: Error {
    case invalidPath
    case missingOrAmbiguous
}

/// Select before import flattens the folder hierarchy. Ancestors retain auth, scripts and settings.
struct PostmanFolderSelection {
    let data: Data
    let root: [String: Any]
    let originalIndices: [Int]
    let requestSelected: Bool

    static func prepare(
        _ collection: Data, folder: String?, folderPointer: String? = nil,
        request: String? = nil, requestPointer: String? = nil
    ) throws -> Self {
        try Task.checkCancellation()
        try WorkspaceFile.checkJSONBounds(collection)
        let bytes =
            collection.starts(with: [0xef, 0xbb, 0xbf])
            ? Data(collection.dropFirst(3)) : collection
        guard let root = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
            throw PostmanImportError.invalid
        }
        let selectors = [folder, folderPointer, request, requestPointer].compactMap { $0 }
        guard let selector = selectors.first else {
            return Self(data: collection, root: root, originalIndices: [], requestSelected: false)
        }
        guard selectors.count == 1 else { throw PostmanFolderSelectionError.invalidPath }
        let requestSelected = request != nil || requestPointer != nil
        // A request may appear one level below the deepest supported folder.
        let maximumDepth = requestSelected ? 33 : 32
        let components: [Component]
        if let pointer = folderPointer ?? requestPointer {
            guard pointer.utf8.count <= maximumDepth * 11 else {
                throw PostmanFolderSelectionError.invalidPath
            }
            let indices = pointer.components(separatedBy: "/item/")
            guard indices.first == "", (1...maximumDepth).contains(indices.count - 1) else {
                throw PostmanFolderSelectionError.invalidPath
            }
            components = try indices.dropFirst().map { token in
                guard let index = Int(token), (0...99999).contains(index), String(index) == token
                else {
                    throw PostmanFolderSelectionError.invalidPath
                }
                return .index(index)
            }
        } else {
            components = try names(selector, maximumDepth: maximumDepth).map(Component.name)
        }
        var indices: [Int] = []
        func select(_ row: [String: Any], depth: Int) throws -> [String: Any] {
            try Task.checkCancellation()
            guard row["request"] == nil, let items = row["item"] as? [[String: Any]] else {
                throw PostmanFolderSelectionError.missingOrAmbiguous
            }
            let final = depth + 1 == components.count
            let leaf = requestSelected && final
            let index: Int
            switch components[depth] {
            case .index(let offset): index = offset
            case .name(let name):
                let matches = items.indices.filter {
                    items[$0]["name"] as? String == name
                        && items[$0][leaf ? "request" : "item"] != nil
                }
                guard matches.count == 1, let match = matches.first else {
                    throw PostmanFolderSelectionError.missingOrAmbiguous
                }
                index = match
            }
            guard items.indices.contains(index), index <= 99999 else {
                throw PostmanFolderSelectionError.missingOrAmbiguous
            }
            let item = items[index]
            if leaf {
                guard item["item"] == nil,
                    item["request"] is [String: Any] || item["request"] is String
                else { throw PostmanFolderSelectionError.missingOrAmbiguous }
            } else {
                guard item["item"] is [[String: Any]], item["request"] == nil else {
                    throw PostmanFolderSelectionError.missingOrAmbiguous
                }
            }
            indices.append(index)
            let chosen = final ? item : try select(item, depth: depth + 1)
            var selected = row
            selected["item"] = [chosen]
            return selected
        }
        let selected = try select(root, depth: 0)
        let data = try JSONSerialization.data(withJSONObject: selected)
        return Self(
            data: data, root: selected, originalIndices: indices, requestSelected: requestSelected)
    }

    private enum Component { case name(String), index(Int) }

    private static func names(_ path: String, maximumDepth: Int) throws -> [String] {
        guard path.hasPrefix("/"), path.utf8.count <= 4096 else {
            throw PostmanFolderSelectionError.invalidPath
        }
        let tokens = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        guard !tokens.isEmpty, tokens.count <= maximumDepth else {
            throw PostmanFolderSelectionError.invalidPath
        }
        return try tokens.map { token -> String in
            let bytes = Array(token.utf8)
            var result: [UInt8] = []
            var index = 0
            while index < bytes.count {
                let byte = bytes[index]
                index += 1
                if byte == 126 {
                    guard index < bytes.count, bytes[index] == 48 || bytes[index] == 49 else {
                        throw PostmanFolderSelectionError.invalidPath
                    }
                    result.append(bytes[index] == 48 ? 126 : 47)
                    index += 1
                } else {
                    result.append(byte)
                }
            }
            return String(decoding: result, as: UTF8.self)
        }
    }
}
