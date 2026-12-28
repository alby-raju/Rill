// Standalone CI executable. Use the parser shipped with the selected Swift toolchain.
// Never execute package code, resolve dependencies, load macros or print source excerpts.
import Foundation
import SwiftParser
import SwiftParserDiagnostics
import SwiftSyntax

private func diagnostic(_ id: String, path: String, line: Int) {
    FileHandle.standardError.write(Data("\(id) \(path):\(line)\n".utf8))
}

private enum Rule: String, CaseIterable {
    case trust = "swift-tls-verification"
    case protocolVersion = "swift-legacy-tls"
    case accessibility = "swift-keychain-always"
    case archive = "swift-insecure-archive"
    case shell = "swift-shell-execution"
    case executable = "swift-untrusted-executable"
    case query = "swift-dynamic-query"
    case script = "swift-dynamic-script"
    case digest = "swift-weak-digest"
    case cipher = "swift-weak-cipher"
    case randomness = "swift-weak-random"
    case preferences = "swift-secret-preference"
    case logging = "swift-secret-log"
}

private struct Finding: Hashable {
    let rule: Rule
    let line: Int
}

// Track simple local bindings and assignments in lexical order. Unknown text is
// unsafe in code/format contexts. Secret names are hints, not type information.
private struct Value {
    var literal: String?
    var secret = false
    var shell = false
    var external = false
    var environment = false
    var command = false

    // Preserve risk through wrappers without treating a transformed string as a literal.
    mutating func absorb(_ other: Value) {
        secret = secret || other.secret
        external = external || other.external
        environment = environment || other.environment
        command = command || other.command
    }
}

private func sensitive(_ name: String) -> Bool {
    let key = name.lowercased().filter(\.isLetter)
    return [
        "password", "passphrase", "secret", "clientsecret", "apikey", "privatekey",
        "accesstoken", "refreshtoken", "authtoken", "bearertoken", "idtoken", "token",
        "authorization", "authorizationheader", "sessioncookie", "sessiontoken",
    ].contains(key)
        || ["password", "apikey", "accesstoken", "clientsecret", "privatekey"].contains {
            key.hasSuffix($0)
        }
}

private func name(_ expression: ExprSyntax) -> String? {
    let token =
        expression.as(DeclReferenceExprSyntax.self)?.baseName
        ?? expression.as(MemberAccessExprSyntax.self)?.declName.baseName
    guard let token else { return nil }
    return token.text.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
}

// A single, order-independent hop from a direct return to its callers.
// Without type checking we cannot disambiguate overloads or same-named methods.
private final class ReturnIndex: SyntaxVisitor {
    private var seen = Set<String>()
    private var evaluator: Scanner?
    private(set) var sources: [String: Value] = [:]

    func collect(_ tree: SourceFileSyntax) {
        evaluator = Scanner(tree: tree)
        walk(tree)
        evaluator = nil
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        let key = node.name.text
        guard seen.insert(key).inserted else {
            sources[key] = nil
            return .visitChildren
        }
        guard let body = node.body, body.statements.count == 1,
            let item = body.statements.first?.item,
            let expression = item.as(ReturnStmtSyntax.self)?.expression ?? item.as(ExprSyntax.self),
            let result = evaluator?.value(expression),
            result.secret || result.external || result.environment || result.command
        else { return .visitChildren }
        sources[key] = result
        return .visitChildren
    }
}

private final class Scanner: SyntaxVisitor {
    private let locations: SourceLocationConverter
    private let returns: [String: Value]
    private struct Scope {
        var values: [String: Value] = [:]
        var declarations = Set<String>()
    }
    private var scopes = [Scope()]
    private(set) var findings = Set<Finding>()

    init(tree: SourceFileSyntax, returns: [String: Value] = [:]) {
        locations = SourceLocationConverter(fileName: "", tree: tree)
        self.returns = returns
        super.init(viewMode: .sourceAccurate)
    }

    private func report(_ rule: Rule, at node: some SyntaxProtocol) {
        let line = locations.location(for: node.positionAfterSkippingLeadingTrivia).line
        findings.insert(Finding(rule: rule, line: line))
    }

    override func visit(_ node: CodeBlockItemListSyntax) -> SyntaxVisitorContinueKind {
        scopes.append(Scope())
        return .visitChildren
    }

    override func visitPost(_ node: CodeBlockItemListSyntax) { scopes.removeLast() }

    override func visit(_ node: MemberBlockItemListSyntax) -> SyntaxVisitorContinueKind {
        scopes.append(Scope())
        return .visitChildren
    }

    override func visitPost(_ node: MemberBlockItemListSyntax) { scopes.removeLast() }

    override func visit(_ node: IfExprSyntax) -> SyntaxVisitorContinueKind {
        scopes.append(Scope())
        return .visitChildren
    }

    override func visitPost(_ node: IfExprSyntax) { scopes.removeLast() }

    fileprivate func value(_ expression: ExprSyntax) -> Value {
        if expression.is(DeclReferenceExprSyntax.self), let id = name(expression) {
            for scope in scopes.reversed() {
                if let binding = scope.values[id] { return binding }
            }
            return Value(secret: sensitive(id))
        }
        if let literal = expression.as(StringLiteralExprSyntax.self) {
            if let text = literal.representedLiteralValue {
                let program = text.split(separator: "/").last
                return Value(
                    literal: text,
                    shell: ["sh", "bash", "zsh", "dash", "ksh", "csh", "fish"].contains {
                        $0 == program
                    })
            }
            var result = Value()
            for segment in literal.segments {
                if let interpolation = segment.as(ExpressionSegmentSyntax.self),
                    let first = interpolation.expressions.first
                {
                    result.absorb(value(first.expression))
                }
            }
            return result
        }
        if let boolean = expression.as(BooleanLiteralExprSyntax.self) {
            return Value(literal: boolean.literal.text)
        }
        if let array = expression.as(ArrayExprSyntax.self) {
            var result = Value()
            var isCommand = false
            for element in array.elements {
                let item = value(element.expression)
                result.absorb(item)
                if isCommand && (item.external || item.environment) { result.command = true }
                isCommand = item.literal == "-c"
            }
            return result
        }
        if let entries = expression.as(DictionaryExprSyntax.self)?.content.as(
            DictionaryElementListSyntax.self)
        {
            var result = Value()
            for entry in entries { result.absorb(value(entry.value)) }
            return result
        }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            let id = member.declName.baseName.text
            let base = member.base.flatMap(name)
            var result = Value(secret: sensitive(id))
            if (id == "general" && base == "NSPasteboard")
                || (id == "arguments" && base == "CommandLine")
            {
                result.external = true
            }
            if id == "environment" && base == "processInfo" { result.environment = true }
            if let parent = member.base { result.absorb(value(parent)) }
            return result
        }
        if let item = expression.as(SubscriptCallExprSyntax.self) {
            var result = Value()
            result.absorb(value(item.calledExpression))
            if let key = item.arguments.first, let label = value(key.expression).literal,
                sensitive(label)
            {
                result.secret = true
            }
            return result
        }
        if let call = expression.as(FunctionCallExprSyntax.self) {
            var result = Value()
            result.absorb(value(call.calledExpression))
            if let method = name(call.calledExpression) {
                if let source = returns[method] { result.absorb(source) }
                if method == "readLine" { result.external = true }
                if method == "getenv" { result.environment = true }
            }
            for argument in call.arguments {
                let input = value(argument.expression)
                result.absorb(input)
                if argument.label?.text == "fileURLWithPath" { result.shell = input.shell }
                if argument.label?.text == "forKey", let key = input.literal, sensitive(key) {
                    result.secret = true
                }
            }
            return result
        }
        if let sequence = expression.as(SequenceExprSyntax.self) {
            var result = Value()
            for element in sequence.elements { result.absorb(value(element)) }
            return result
        }
        if let wrapper = expression.as(ForceUnwrapExprSyntax.self) {
            return value(wrapper.expression)
        }
        if let wrapper = expression.as(OptionalChainingExprSyntax.self) {
            return value(wrapper.expression)
        }
        if let wrapper = expression.as(TryExprSyntax.self) { return value(wrapper.expression) }
        if let wrapper = expression.as(AwaitExprSyntax.self) { return value(wrapper.expression) }
        if let tuple = expression.as(TupleExprSyntax.self), tuple.elements.count == 1,
            let first = tuple.elements.first
        {
            return value(first.expression)
        }
        return Value()
    }

    private func declare(_ identifier: String, initial expression: ExprSyntax?) {
        var binding = expression.map(value) ?? Value()
        binding.secret = binding.secret || sensitive(identifier)
        scopes[scopes.count - 1].declarations.insert(identifier)
        scopes[scopes.count - 1].values[identifier] = binding
    }

    // A write in a nested block may affect the path after it. Preserve risk in the
    // enclosing binding, while later uses inside this block see the actual new value.
    private func assign(_ identifier: String, _ input: Value) {
        let current = scopes.count - 1
        if let owner = scopes.lastIndex(where: { $0.declarations.contains(identifier) }) {
            for index in owner..<current {
                guard var prior = scopes[index].values[identifier] else { continue }
                prior.absorb(input)
                prior.shell = prior.shell || input.shell
                if prior.literal != input.literal { prior.literal = nil }
                scopes[index].values[identifier] = prior
            }
        }
        var binding = input
        binding.secret = binding.secret || sensitive(identifier)
        scopes[current].values[identifier] = binding
    }

    override func visitPost(_ node: PatternBindingSyntax) {
        guard let pattern = node.pattern.as(IdentifierPatternSyntax.self) else { return }
        declare(pattern.identifier.text, initial: node.initializer?.value)
    }

    override func visitPost(_ node: OptionalBindingConditionSyntax) {
        guard let pattern = node.pattern.as(IdentifierPatternSyntax.self),
            let initial = node.initializer
        else { return }
        declare(pattern.identifier.text, initial: initial.value)
    }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard name(node.calledExpression) == "SecItemCopyMatching",
            let output = node.arguments.last?.expression.as(InOutExprSyntax.self),
            let id = name(output.expression)
        else { return }
        assign(id, Value(secret: true))
    }

    // SwiftParser leaves operators unfolded. A simple assignment is a sequence
    // of the left-hand side, an assignment operator, then the right-hand side.
    override func visitPost(_ node: SequenceExprSyntax) {
        let parts = node.elements
        guard let lhs = parts.first, let op = parts.dropFirst().first,
            op.is(AssignmentExprSyntax.self), let rhs = parts.last
        else { return }
        if parts.count == 3 {
            if let key = name(lhs) { checkSetting(key, rhs, at: lhs) }
            if let access = lhs.as(SubscriptCallExprSyntax.self), let first = access.arguments.first
            {
                checkDictionary(first.expression, rhs)
            }
        }
        if lhs.is(DeclReferenceExprSyntax.self), let key = name(lhs) {
            if parts.count == 3 {
                assign(key, value(rhs))
            } else {
                var result = Value(secret: sensitive(key))
                for part in parts.dropFirst(2) { result.absorb(value(part)) }
                assign(key, result)
            }
        }
    }

    private func checkSetting(_ key: String, _ rhs: ExprSyntax, at site: ExprSyntax) {
        switch key {
        case "enableSslCertificateVerification", "validatesDomainName", "validatesCertificateChain",
            "kCFStreamSSLValidatesCertificateChain":
            if value(rhs).literal == "false" { report(.trust, at: site) }
        case "allowInvalidCertificates", "allowsInvalidSSLCertificate", "kCFStreamSSLAllowsAnyRoot",
            "kCFStreamSSLAllowsExpiredCertificates":
            if value(rhs).literal == "true" { report(.trust, at: site) }
        case "certificateVerification":
            if ["none", "noHostnameVerification"].contains(name(rhs)) { report(.trust, at: site) }
        case "tlsMinimumSupportedProtocolVersion", "tlsMinimumSupportedProtocol",
            "minimumTLSVersion":
            if let version = name(rhs)?.lowercased(),
                ["sslv2", "sslv3", "tlsv1", "tlsv10", "tlsv11", "tlsv1_0", "tlsv1_1"].contains(
                    version)
            {
                report(.protocolVersion, at: site)
            }
        case "requiresSecureCoding":
            if value(rhs).literal == "false" { report(.archive, at: site) }
        case "launchPath", "executableURL":
            let input = value(rhs)
            if input.shell { report(.shell, at: site) }
            if input.external { report(.executable, at: site) }
        case "arguments":
            // Environment variables often identify trusted build tools. Passing their
            // contents as a command to an interpreter is a separate risk.
            if value(rhs).command { report(.executable, at: site) }
        default: break
        }
    }

    private func checkDictionary(_ key: ExprSyntax, _ rhs: ExprSyntax) {
        let first = key.as(SequenceExprSyntax.self)?.elements.first ?? key
        if let id = name(first) ?? key.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
            checkSetting(id, rhs, at: key)
        }
    }

    override func visit(_ node: DictionaryElementSyntax) -> SyntaxVisitorContinueKind {
        checkDictionary(node.key, node.value)
        return .visitChildren
    }

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        switch node.baseName.text {
        case "kSecAttrAccessibleAlways", "kSecAttrAccessibleAlwaysThisDeviceOnly":
            report(.accessibility, at: node)
        case "kCCOptionECBMode", "kCCAlgorithmDES", "kCCAlgorithm3DES", "kCCAlgorithmRC4":
            report(.cipher, at: node)
        case "MD5", "SHA1":
            if let access = node.parent?.as(MemberAccessExprSyntax.self),
                access.base.flatMap(name) == "Insecure"
            {
                report(.digest, at: node)
            }
        default: break
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard let function = name(node.calledExpression) else { return .visitChildren }
        let base = node.calledExpression.as(MemberAccessExprSyntax.self)?.base
        let owner = base.flatMap(name)
        let arguments = node.arguments
        func argument(_ label: String) -> ExprSyntax? {
            arguments.first { $0.label?.text == label }?.expression
        }
        switch function {
        case "SecTrustSetExceptions", "setAllowsAnyHTTPSCertificate",
            "setAllowsExpiredCertificates":
            report(.trust, at: node)
        case "SecPolicyCreateSSL":
            if arguments.first.map({ value($0.expression).literal == "true" }) == true,
                arguments.last?.expression.is(NilLiteralExprSyntax.self) == true
            {
                report(.trust, at: node)
            }
        case "unarchiveObject", "unarchiveTopLevelObjectWithData":
            if owner == "NSKeyedUnarchiver" { report(.archive, at: node) }
        case "archivedData":
            if let option = argument("requiringSecureCoding"), value(option).literal == "false" {
                report(.archive, at: node)
            }
        case "system", "popen":
            if base == nil && node.calledExpression.is(DeclReferenceExprSyntax.self)
                || owner == "Darwin" || owner == "Glibc"
            {
                report(.shell, at: node)
            }
        case "run", "launchedProcess", "launchedTask":
            if let path = argument("executableURL") ?? argument("launchPath") {
                let input = value(path)
                if input.shell { report(.shell, at: node) }
                if input.external { report(.executable, at: node) }
            }
            if let list = argument("arguments"), value(list).command {
                report(.executable, at: node)
            }
        case "NSPredicate", "NSExpression":
            if let format = argument("format"), value(format).literal == nil {
                report(.query, at: node)
            }
        case "sqlite3_exec", "sqlite3_prepare", "sqlite3_prepare_v2", "sqlite3_prepare_v3":
            if let query = arguments.dropFirst().first, value(query.expression).literal == nil {
                report(.query, at: node)
            }
        case "evaluateJavaScript", "NSAppleScript":
            if let script = arguments.first, value(script.expression).literal == nil {
                report(.script, at: node)
            }
        case "CC_MD5", "CC_MD5_Init", "CC_SHA1", "CC_SHA1_Init":
            report(.digest, at: node)
        case "rand", "srand", "drand48", "srand48", "lrand48", "srandom":
            report(.randomness, at: node)
        case "random":
            if owner == "Darwin" || owner == "Glibc" { report(.randomness, at: node) }
        case "set", "setValue":
            if let key = argument("forKey"), let first = arguments.first,
                value(first.expression).secret || value(key).literal.map(sensitive) == true
            {
                report(.preferences, at: node)
            }
        case "print", "debugPrint", "dump", "NSLog", "os_log":
            if arguments.contains(where: { value($0.expression).secret }) {
                report(.logging, at: node)
            }
        case "log", "debug", "info", "warning", "error", "notice", "fault", "critical":
            if let owner, ["logger", "log", "oslog"].contains(owner.lowercased()),
                arguments.contains(where: { value($0.expression).secret })
            {
                report(.logging, at: node)
            }
        default: break
        }
        return .visitChildren
    }
}

private enum ScanError: Error, Equatable {
    case encoding
    case parse(Int)
    case roundTrip
}

private func parse(_ data: Data) throws -> SourceFileSyntax {
    guard let source = String(data: data, encoding: .utf8), !source.utf8.contains(0) else {
        throw ScanError.encoding
    }
    let tree = Parser.parse(source: source)
    if tree.hasError {
        let position =
            ParseDiagnosticsGenerator.diagnostics(for: tree).first?.position ?? tree.position
        let locations = SourceLocationConverter(fileName: "", tree: tree)
        throw ScanError.parse(locations.location(for: position).line)
    }
    guard tree.description.utf8.elementsEqual(data) else { throw ScanError.roundTrip }
    return tree
}

private func analyze(_ trees: [SourceFileSyntax]) -> [Set<Finding>] {
    let index = ReturnIndex(viewMode: .sourceAccurate)
    for tree in trees { index.collect(tree) }
    return trees.map { tree in
        let visitor = Scanner(tree: tree, returns: index.sources)
        visitor.walk(tree)
        return visitor.findings
    }
}

private func selfTest() -> Bool {
    let examples: [(Rule, String, String)] = [
        (
            .trust, "client.enableSslCertificateVerification = false",
            "client.enableSslCertificateVerification = true"
        ),
        (.trust, "SecPolicyCreateSSL(true, nil)", "SecPolicyCreateSSL(true, host)"),
        (
            .trust, "let x = [kCFStreamSSLValidatesCertificateChain as String: false]",
            "let x = [kCFStreamSSLValidatesCertificateChain as String: true]"
        ),
        (
            .trust, "let off = false\nclient.validatesDomainName = off",
            "client.certificateVerification = .fullVerification"
        ),
        (
            .protocolVersion, "session.tlsMinimumSupportedProtocolVersion = .TLSv11",
            "session.tlsMinimumSupportedProtocolVersion = .TLSv12"
        ),
        (
            .accessibility, "item[key] = kSecAttrAccessibleAlways",
            "item[key] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly"
        ),
        (
            .archive, "NSKeyedUnarchiver.unarchiveObject(with: data)",
            "NSKeyedUnarchiver.unarchivedObject(ofClass: Item.self, from: data)"
        ),
        (.shell, "Darwin.system(input)", "Font.system(.headline)"),
        (
            .shell, #"let bin = "/bin/sh"; proc.executableURL = URL(fileURLWithPath: bin)"#,
            #"proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")"#
        ),
        (
            .executable,
            "let p = NSPasteboard.general.string(forType: .string)!\nlet url = URL(fileURLWithPath: p)\nproc.executableURL = url",
            "let p = readLine()\nproc.arguments = [p]"
        ),
        (
            .executable,
            #"let env = ProcessInfo.processInfo.environment; proc.arguments = ["-c", env["BUILD"]!]"#,
            #"proc.arguments = ["--label", ProcessInfo.processInfo.environment["NAME"]!]"#
        ),
        (
            .query, #"let sql = "SELECT \(input)"; sqlite3_exec(db, sql, nil, nil, nil)"#,
            #"let sql = "SELECT ?"; sqlite3_prepare_v2(db, sql, -1, &stmt, nil)"#
        ),
        (
            .query, #"NSPredicate(format: "a == \(value)")"#,
            #"NSPredicate(format: "a == %@", value)"#
        ),
        (.script, "view.evaluateJavaScript(input)", #"view.evaluateJavaScript("document.title")"#),
        (
            .digest, "let hash = Insecure.SHA1.hash(data: data)",
            "let hash = SHA256.hash(data: data)"
        ),
        (.cipher, "let options = kCCOptionECBMode", "let options = kCCOptionPKCS7Padding"),
        (.randomness, "let n = Darwin.random()", "let n = Int.random(in: 0...9)"),
        (
            .preferences, #"let value = account.password; defaults.set(value, forKey: "field")"#,
            #"defaults.set(true, forKey: "passwordEnabled")"#
        ),
        (
            .logging, #"let auth = login.accessToken; let text = "TOKEN: \(auth)"; print(text)"#,
            #"print("login.accessToken")"#
        ),
        (
            .logging,
            "SecItemCopyMatching(query, &result)\nlet data = result as? Data\nlogger.info(data)",
            "var value = login.apiKey\nvalue = publicText\nprint(value)"
        ),
        (
            .logging, "var data = publicValue\ndata = input.apiKey\nNSLog(data)",
            "let data = login.password\ndo { let data = publicValue; print(data) }"
        ),
        (
            .logging, "var text = title\nif debug { text = login.password }\nprint(text)",
            "let text = title\nif let text = login.password { consume(text) }\nprint(text)"
        ),
        (
            .logging, #"let fields = ["value": login.password]; debugPrint(fields)"#,
            #"let fields = ["value": login.name]; debugPrint(fields)"#
        ),
        (
            .executable, #"let args = ["-c", readLine()!]; proc.arguments = args"#,
            #"let args = ["--label", readLine()!]; proc.arguments = args"#
        ),
    ]
    guard Set(examples.map { $0.0 }) == Set(Rule.allCases) else { return false }
    for (rule, unsafe, safe) in examples {
        guard let bad = try? analyze([parse(Data(unsafe.utf8))])[0], bad.count == 1,
            bad.first?.rule == rule, bad.first?.line == unsafe.split(separator: "\n").count,
            let good = try? analyze([parse(Data(safe.utf8))])[0], good.isEmpty
        else {
            diagnostic(rule.rawValue, path: "self-test", line: 1)
            return false
        }
    }
    let caller = """
        let field = readField()
        print(convert(field))
        proc.executableURL = URL(fileURLWithPath: program())
        """
    let source = """
        func readField() -> String { return auth.accessToken }
        func program() -> String { CommandLine.arguments[1] }
        """
    let safe = """
        func readField() -> String { return auth.displayName }
        func program() -> String { "/usr/bin/git" }
        """
    let expected: Set<Finding> = [
        .init(rule: .logging, line: 2), .init(rule: .executable, line: 3),
    ]
    do {
        let use = try parse(Data(caller.utf8))
        let risky = try parse(Data(source.utf8))
        let clean = try parse(Data(safe.utf8))
        guard analyze([use, risky]) == [expected, []], analyze([risky, use]) == [[], expected],
            analyze([clean, use]) == [[], []], analyze([risky, clean, use]) == [[], [], []]
        else { return false }
    } catch { return false }
    for (data, reason) in [
        (Data("func broken(".utf8), ScanError.parse(1)), (Data([0xff]), .encoding),
    ] {
        do {
            _ = try parse(data)
            return false
        } catch let error as ScanError where error == reason {
            continue
        } catch { return false }
    }
    print("Swift security self-test passed: \(Rule.allCases.count) rules")
    return true
}

private func read(_ file: String) -> (path: String, tree: SourceFileSyntax)? {
    // Never allow filenames to inject log lines or CI annotations.
    let path = file.unicodeScalars.map {
        CharacterSet.controlCharacters.contains($0) || $0 == ":" ? "_" : String($0)
    }.joined()
    do {
        return (path, try parse(Data(contentsOf: URL(fileURLWithPath: file))))
    } catch ScanError.parse(let line) {
        diagnostic("swift-parse-error", path: path, line: line)
    } catch ScanError.encoding {
        diagnostic("swift-encoding-error", path: path, line: 1)
    } catch ScanError.roundTrip {
        diagnostic("swift-round-trip-error", path: path, line: 1)
    } catch {
        diagnostic("swift-read-error", path: path, line: 1)
    }
    return nil
}

var files = CommandLine.arguments.dropFirst()
if files == ["--self-test"] { exit(selfTest() ? 0 : 1) }
if files.first == "--" { files = files.dropFirst() }
guard !files.isEmpty else { exit(2) }
private let inputs = files.compactMap { path in
    #if canImport(ObjectiveC)
        return autoreleasepool { read(path) }
    #else
        return read(path)
    #endif
}
private let results = analyze(inputs.map(\.tree))
var failed = results.count != files.count
for (input, findings) in zip(inputs, results) {
    for finding in findings.sorted(by: {
        ($0.line, $0.rule.rawValue) < ($1.line, $1.rule.rawValue)
    }) {
        diagnostic(finding.rule.rawValue, path: input.path, line: finding.line)
        failed = true
    }
}
if failed { exit(1) }
print("Swift security passed: \(files.count) files")
