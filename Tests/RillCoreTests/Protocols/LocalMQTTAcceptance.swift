import XCTest

@testable import RillCore

extension BrokerProtocolTests {
    /// A real broker clears RETAIN on a live delivery and sets it on subscription replay.
    /// These expectations intentionally differ from the byte-for-byte echo fixture.
    func exerciseMosquitto(port: UInt16) async throws {
        for version in MQTTVersion.allCases {
            var config = MQTTConfiguration()
            config.endpoint = "mqtt://127.0.0.1:\(port)"
            config.version = version
            config.username = "rill"
            config.password = "invalid"
            config.timeout = 5
            let denied = MQTTClient()
            do {
                try await denied.connect(config, onEvent: { _ in })
                XCTFail("Invalid broker credentials accepted")
            } catch BrokerError.rejected {}
            await denied.stop()
            let topic = "events/\(UUID().uuidString)"
            config.password = "local-only"
            let client = MQTTClient()
            let events = BrokerEvents()
            try await client.connect(config, onEvent: { await events.add($0) })
            try await client.subscribe(topic + "/+", qos: .exactlyOnce)
            for qos in MQTTQoS.allCases {
                let payload = Data("message-\(qos.rawValue)".utf8)
                try await client.publish(
                    topic: topic + "/update", payload: payload, qos: qos, retain: true,
                    contentType: version == .v5 ? "text/plain" : nil, payloadIsUTF8: true)
            }
            for _ in 0..<250 {
                if await events.snapshot().count == 3 { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let received = await events.snapshot()
            XCTAssertEqual(received.map(\.qos), MQTTQoS.allCases)
            XCTAssertEqual(
                received.map(\.payload),
                MQTTQoS.allCases.map { Data("message-\($0.rawValue)".utf8) })
            XCTAssertTrue(
                received.allSatisfy { !$0.retained && $0.destination == topic + "/update" })
            if version == .v5 {
                XCTAssertTrue(received.allSatisfy { $0.contentType == "text/plain" })
            }
            await client.stop()
            let replay = MQTTClient()
            config.clientID = UUID().uuidString
            let retained = BrokerEvents()
            try await replay.connect(config, onEvent: { await retained.add($0) })
            try await replay.subscribe(topic + "/#", qos: .exactlyOnce)
            for _ in 0..<250 {
                if await retained.snapshot().count == 1 { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let latest = await retained.snapshot()
            XCTAssertEqual(latest.count, 1)
            XCTAssertEqual(latest.first?.retained, true)
            XCTAssertEqual(latest.first?.qos, .exactlyOnce)
            XCTAssertEqual(latest.first?.payload, Data("message-2".utf8))
            await replay.stop()
        }
    }
}
