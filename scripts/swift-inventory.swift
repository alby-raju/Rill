// Advisory source inventory. Build with the SwiftSyntax shipped with the selected Xcode.
// Token references are leads for review. AppKit can dispatch with no direct call site.
import Foundation
import SwiftParser
import SwiftSyntax

private final class Inventory: SyntaxVisitor {
    struct Declaration {
        let name: String
        let scope: String
        let path: String
        let line: Int
        let debug: Bool
    }

    private(set) var classes: [Declaration] = []
    private(set) var unchecked = 0
    private(set) var mentions = [String: Set<String>]()
    private var path = ""
    private var locations: SourceLocationConverter?

    func scan(_ path: String, text: String) {
        self.path = path
        let tree = Parser.parse(source: text)
        locations = SourceLocationConverter(fileName: path, tree: tree)
        walk(tree)
        locations = nil
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        guard let locations else { return .visitChildren }
        var owners = [node.name.text]
        var scope = node.parent
        var debug = false
        while let ancestor = scope {
            if ancestor.as(IfConfigClauseSyntax.self)?.condition?.trimmedDescription == "DEBUG" {
                debug = true
            }
            if let name = ancestor.as(ClassDeclSyntax.self)?.name.text
                ?? ancestor.as(StructDeclSyntax.self)?.name.text
                ?? ancestor.as(EnumDeclSyntax.self)?.name.text
                ?? ancestor.as(ExtensionDeclSyntax.self)?.extendedType.trimmedDescription
            {
                owners.append(name)
            }
            scope = ancestor.parent
        }
        classes.append(
            Declaration(
                name: node.name.text, scope: owners.reversed().joined(separator: "."),
                path: path, line: node.startLocation(converter: locations).line, debug: debug))
        return .visitChildren
    }

    override func visit(_ node: InheritedTypeSyntax) -> SyntaxVisitorContinueKind {
        if node.type.trimmedDescription == "@unchecked Sendable" { unchecked += 1 }
        return .visitChildren
    }

    override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind {
        if case .identifier(let name) = token.tokenKind, name.first?.isUppercase == true {
            mentions[name, default: []].insert(path)
        }
        return .skipChildren
    }
}

private let inventory = Inventory(viewMode: .sourceAccurate)
let root = URL(fileURLWithPath: "Sources", isDirectory: true)
let files = try FileManager.default.subpathsOfDirectory(atPath: root.path)
    .filter { $0.hasSuffix(".swift") }.sorted()
for file in files {
    let text = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
    let lines = text.utf8.count(where: { $0 == 10 }) + (text.hasSuffix("\n") ? 0 : 1)
    if lines > 800 { print("Review", lines, file) }
    inventory.scan(file, text: text)
}
private let tests = Inventory(viewMode: .sourceAccurate)
let testRoot = URL(fileURLWithPath: "Tests", isDirectory: true)
for file in try FileManager.default.subpathsOfDirectory(atPath: testRoot.path).sorted()
where file.hasSuffix(".swift") {
    try tests.scan(
        file, text: String(contentsOf: testRoot.appendingPathComponent(file), encoding: .utf8))
}
for entry in inventory.classes {
    let references = (inventory.mentions[entry.name] ?? []).subtracting([entry.path]).sorted()
    let testFiles = (tests.mentions[entry.name] ?? []).sorted()
    print(
        entry.debug ? "DEBUG" : "Class", entry.scope, "\(entry.path):\(entry.line)",
        "mentions", references.joined(separator: ","), "tests", testFiles.joined(separator: ","))
}
print(
    "Totals", files.count, "files", inventory.classes.count, "classes",
    inventory.classes.filter(\.debug).count, "DEBUG classes", inventory.unchecked, "unchecked")
