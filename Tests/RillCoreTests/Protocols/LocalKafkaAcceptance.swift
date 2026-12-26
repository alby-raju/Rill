import Foundation
import XCTest

@testable import RillCore

extension KafkaSessionTests {
    /// The Apache CLI has already written one record at offset zero.
    func exerciseLocalKafka(port: UInt16) async throws {
        var configuration = KafkaConfiguration()
        configuration.bootstrapServers = "127.0.0.1:\(port)"
        configuration.topic = "rill-acceptance"
        configuration.groupID = "rill-test-observer"
        configuration.security = .plaintext
        let session = KafkaSession()
        let captured = LiveRecords()
        try await session.start(configuration) { await captured.add($0) }
        var sent = 0
        do {
            // Initial end-offset assignment is asynchronous. Require live delivery,
            // then one additional, ordered message after the consumer is ready.
            for _ in 0..<40 {
                sent += 1
                try await session.publish(
                    Data("fresh-\(sent)".utf8), contentType: "text/plain")
                try await Task.sleep(for: .milliseconds(100))
                if await captured.snapshot().contains(where: { $0.direction == .inbound }) { break }
            }
            guard await captured.snapshot().contains(where: { $0.direction == .inbound }) else {
                throw BrokerError.timeout
            }
            sent += 1
            try await session.publish(Data("fresh-\(sent)".utf8), contentType: "text/plain")
            for _ in 0..<100 {
                if await captured.snapshot().contains(where: {
                    $0.direction == .inbound && $0.text.hasSuffix("\nfresh-\(sent)")
                }) {
                    break
                }
                try await Task.sleep(for: .milliseconds(50))
            }
        } catch {
            await session.stop()
            throw error
        }
        await session.stop()
        let records = await captured.snapshot()
        let delivered = records.filter { $0.direction == .inbound }.map(\.text)
        XCTAssertFalse(records.contains { $0.kind == .error })
        XCTAssertEqual(
            records.filter { $0.direction == .outbound }.map(\.text),
            (1...sent).map { "Publish acknowledged · partition 0 · offset \($0)" })
        guard (2...sent).contains(delivered.count) else {
            return XCTFail("Expected live deliveries only, excluding pre-existing offset zero.")
        }
        XCTAssertEqual(
            delivered,
            ((sent - delivered.count + 1)...sent).map {
                "Topic: rill-acceptance · partition 0 · offset \($0)\nContent-Type: text/plain\nfresh-\($0)"
            })
        do {
            try await session.publish(Data("after-stop".utf8))
            XCTFail("Publisher accepted a record after stop.")
        } catch {}
        print("RILL_LOCAL_KAFKA_OK sent=\(sent) received=\(delivered.count)")
    }
}
