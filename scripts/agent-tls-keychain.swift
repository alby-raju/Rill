// Integration test helper only. The parent owns the private scratch directory and
// closes stdin after the clients disconnect. Never use a user's default keychain for import.
import Darwin
import Foundation
import Security

struct Failure: Error {
    let operation: String
    let status: OSStatus

    init(_ operation: String, _ status: OSStatus = errSecParam) {
        self.operation = operation
        self.status = status
    }
}

func check(_ operation: String, _ status: OSStatus) throws {
    guard status == errSecSuccess else { throw Failure(operation, status) }
}

func withKeychain<T>(_ body: (SecKeychain) throws -> T) throws -> T {
    let password = UUID().uuidString + UUID().uuidString
    let name = FileManager.default.currentDirectoryPath + "/" + UUID().uuidString + ".keychain"
    var created: SecKeychain?
    try check(
        "create",
        SecKeychainCreate(name, UInt32(password.utf8.count), password, false, nil, &created))
    guard let keychain = created else { throw Failure("empty keychain") }
    let result = Result { try body(keychain) }
    // Delete only the handle created above, even on an import error or parent EOF.
    try check("delete test keychain", SecKeychainDelete(keychain))
    return try result.get()
}

func importIdentity(_ stem: String, into keychain: SecKeychain, password: String, acl: SecAccess)
    throws -> Data
{
    let archive = try Data(contentsOf: URL(fileURLWithPath: stem + ".p12"))
    let options: [CFString: Any] = [
        kSecImportExportPassphrase: password, kSecImportExportKeychain: keychain,
        kSecImportExportAccess: acl,
    ]
    var items: CFArray?
    try check("import \(stem)", SecPKCS12Import(archive as CFData, options as CFDictionary, &items))
    guard let rows = items as? [[String: Any]], rows.count == 1,
        let identity = rows.first?[kSecImportItemIdentity as String],
        CFGetTypeID(identity as CFTypeRef) == SecIdentityGetTypeID()
    else { throw Failure("identity import") }
    var result: CFTypeRef?
    let query: [CFString: Any] = [
        kSecClass: kSecClassIdentity, kSecValueRef: identity,
        kSecMatchSearchList: [keychain], kSecReturnPersistentRef: true,
    ]
    try check("persistent reference", SecItemCopyMatching(query as CFDictionary, &result))
    guard let reference = result as? Data, !reference.isEmpty else { throw Failure("reference") }
    return reference
}

func settings() throws -> [String] {
    var items: CFArray?
    var primary: SecKeychain?
    try check("search list", SecKeychainCopySearchList(&items))
    try check("default", SecKeychainCopyDefault(&primary))
    guard let primary, let list = items as? [SecKeychain] else { throw Failure("settings") }
    return try ([primary] + list).map { keychain in
        var size = UInt32(PATH_MAX)
        var path = [CChar](repeating: 0, count: Int(size))
        try check("keychain path", SecKeychainGetPath(keychain, &size, &path))
        return String(decoding: path.prefix(Int(size)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

// A file Keychain outside the search list can yield a reference that another
// process cannot resolve. Append only our new Keychain. SecKeychainDelete removes
// it on exit, without restoring an old snapshot over concurrent user changes.
func makeDiscoverable(_ keychain: SecKeychain, original: [String]) throws {
    var items: CFArray?
    try check("search list", SecKeychainCopySearchList(&items))
    guard let list = items as? [SecKeychain], !list.isEmpty else { throw Failure("search list") }
    if list.contains(where: { CFEqual($0, keychain) }) { return }
    guard try settings() == original else { throw Failure("settings changed during setup") }
    try check("append test keychain", SecKeychainSetSearchList((list + [keychain]) as CFArray))
}

func run() throws {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    guard CommandLine.arguments.count == 2, CommandLine.arguments[1].hasSuffix("/RillCLI"),
        root.lastPathComponent.hasPrefix("rill-agent-tls-"),
        let password = readLine(), !password.isEmpty
    else { throw Failure("fixture setup") }
    var trusted: SecTrustedApplication?
    try check("test CLI", SecTrustedApplicationCreateFromPath(CommandLine.arguments[1], &trusted))
    guard let trusted else { throw Failure("test CLI") }
    var access: SecAccess?
    try check(
        "test ACL",
        SecAccessCreate("Rill disposable TLS trial" as CFString, [trusted] as CFArray, &access))
    guard let access else { throw Failure("test ACL") }
    let before = try settings()
    let stale = try withKeychain {
        try importIdentity("stale", into: $0, password: password, acl: access)
    }
    try withKeychain { keychain in
        try makeDiscoverable(keychain, original: before)
        let refs = [
            "client": try importIdentity("client", into: keychain, password: password, acl: access),
            "lapsed": try importIdentity("lapsed", into: keychain, password: password, acl: access),
            "stale": stale,
        ]
        guard try settings().first == before.first else { throw Failure("default changed") }
        try JSONEncoder().encode(refs).write(
            to: root.appendingPathComponent("references.json"), options: .withoutOverwriting)
        print("ready")
        fflush(stdout)
        _ = readLine()
    }
    guard try settings() == before else { throw Failure("check keychain settings") }
    print("removed")
}

umask(0o077)
signal(SIGINT, SIG_IGN)
signal(SIGPIPE, SIG_IGN)
do {
    try run()
} catch let error as Failure {
    print("Keychain fixture failed at \(error.operation) (\(error.status))")
    exit(1)
} catch {
    print("Keychain fixture file error")
    exit(1)
}
