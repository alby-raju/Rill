import XCTest

@testable import RillCore

@MainActor final class NativeProcessTests: XCTestCase {
    func testDeadlineIncludesPipesKeptOpenAfterDirectChildExits() async throws {
        // A short-lived fixture hands off all three descriptors without reading stdin.
        // The runner must stop waiting even when the original process is already gone.
        let start = ContinuousClock.now
        do {
            _ = try await BoundedProcess.run(
                executable: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", "exec 3<&0; /bin/sleep 3 <&3 & exit 0"],
                input: Data(repeating: 1, count: 1024 * 1024), timeout: 0.2)
            XCTFail("An inherited pipe must not outlive the deadline")
        } catch ProcessRunError.timeout {}
        XCTAssertLessThan(start.duration(to: .now), .seconds(2))
    }
    func testLargeDuplexProcessDrainsBothStreamsWithoutTruncation() async throws {
        let payload = Data(repeating: 97, count: 512 * 1024)
        let result = try await BoundedProcess.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "printf diagnostic >&2; /bin/cat"], input: payload,
            outputLimit: payload.count, diagnosticsLimit: 10)
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.output, payload)
        XCTAssertEqual(result.diagnostics, Data("diagnostic".utf8))
    }
    func testBoundedProcessDoesNotInterpretArgumentsAndLimitsOutput() async throws {
        let literal = Data("literal $(no-shell) 🐟".utf8)
        let result = try await BoundedProcess.run(
            executable: URL(fileURLWithPath: "/bin/cat"), arguments: [], input: literal)
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.output, literal)
        do {
            _ = try await BoundedProcess.run(
                executable: URL(fileURLWithPath: "/usr/bin/yes"), arguments: [], outputLimit: 65536)
            XCTFail("Output must be bounded")
        } catch { XCTAssertTrue(error is ProcessRunError) }
        do {
            _ = try await BoundedProcess.run(
                executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"], timeout: 0.1)
            XCTFail("Deadline must stop child")
        } catch { XCTAssertTrue(error is ProcessRunError) }
        let task = Task {
            try await BoundedProcess.run(
                executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"])
        }
        try await Task.sleep(for: .milliseconds(30))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancellation must stop child")
        } catch { XCTAssertTrue(error is CancellationError) }
    }
    func testBundledProtocImportsAndMissingImportBoundary() async throws {
        guard let path = ProcessInfo.processInfo.environment["RILL_TEST_PROTOC_PATH"],
            let includes = ProcessInfo.processInfo.environment["RILL_TEST_PROTO_INCLUDE"]
        else { throw XCTSkip("Selected Protobuf compiler required") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "rill-proto-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("independent.proto")
        try
            #"syntax = "proto3"; package rill.fixture; import "google/protobuf/timestamp.proto"; message Payload { string message = 1; google.protobuf.Timestamp time = 2; } service Echo { rpc One(Payload) returns(Payload); rpc Stream(stream Payload) returns(stream Payload); }"#
            .write(to: source, atomically: false, encoding: .utf8)
        let schema = try await ProtobufCompiler.compile(
            source, compiler: URL(fileURLWithPath: path),
            wellKnownRoot: URL(fileURLWithPath: includes))
        XCTAssertEqual(schema.methods.count, 2)
        let encoded = try schema.encode(
            json: #"{"message":"new fixture","time":"2026-10-24T00:00:00Z"}"#,
            message: "rill.fixture.Payload")
        XCTAssertTrue(
            try schema.decode(data: encoded, message: "rill.fixture.Payload").contains(
                "new fixture"))
        try #"syntax = "proto3"; import "missing.proto";"#.write(
            to: source, atomically: false, encoding: .utf8)
        do {
            _ = try await ProtobufCompiler.compile(source, compiler: URL(fileURLWithPath: path))
            XCTFail("Missing import must fail")
        } catch {}
        try #"syntax = "proto3"; import "../outside.proto";"#.write(
            to: source, atomically: false, encoding: .utf8)
        do {
            _ = try await ProtobufCompiler.compile(source, compiler: URL(fileURLWithPath: path))
            XCTFail("Escaping import must fail")
        } catch {}
    }
    func testBundledProtocResolvesDirectoryAliasesAndRejectsEscapingSources() async throws {
        guard let compiler = ProcessInfo.processInfo.environment["RILL_TEST_PROTOC_PATH"]
        else { throw XCTSkip("Selected Protobuf compiler required") }
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directory = root.appendingPathComponent("schema")
        let alias = root.appendingPathComponent("linked directory")
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        try files.createSymbolicLink(at: alias, withDestinationURL: directory)
        let source = alias.appendingPathComponent("echo.proto")
        try
            #"syntax = "proto3"; message Payload {} service Echo { rpc One(Payload) returns(Payload); }"#
            .write(to: source, atomically: false, encoding: .utf8)
        let executable = URL(fileURLWithPath: compiler)
        let schema = try await ProtobufCompiler.compile(source, compiler: executable)
        XCTAssertEqual(schema.methods.map(\.id), ["Echo/One"])

        let outside = root.appendingPathComponent("outside.proto")
        try files.moveItem(at: source, to: outside)
        try files.createSymbolicLink(at: source, withDestinationURL: outside)
        do {
            _ = try await ProtobufCompiler.compile(source, compiler: executable)
            XCTFail("A source outside its import root must fail preflight")
        } catch ProtobufError.malformed {}
    }
}
