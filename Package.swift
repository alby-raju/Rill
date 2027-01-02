// swift-tools-version: 6.2.3
import PackageDescription

#if os(macOS)
    let package = Package(
        name: "Rill", platforms: [.macOS(.v15)],
        products: [
            .executable(name: "Rill", targets: ["Rill"]),
            .executable(name: "RillCLI", targets: ["RillCLI"]),
        ],
        dependencies: [
            .package(url: "https://github.com/jpsim/Yams.git", exact: "6.3.0"),
            .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.21"),
            .package(url: "https://github.com/grpc/grpc-swift-2.git", exact: "2.4.4"),
            .package(url: "https://github.com/grpc/grpc-swift-nio-transport.git", exact: "2.13.3"),
            .package(url: "https://github.com/apple/swift-protobuf.git", exact: "1.43.0"),
            .package(
                url: "https://github.com/swift-server/swift-kafka-client.git", exact: "1.0.0"),
            .package(url: "https://github.com/apple/swift-log.git", exact: "1.18.0"),
        ],
        targets: [
            .target(
                name: "RillCore",
                dependencies: [
                    .product(name: "Yams", package: "Yams"),
                    .product(name: "ZIPFoundation", package: "ZIPFoundation"),
                    .product(name: "GRPCCore", package: "grpc-swift-2"),
                    .product(
                        name: "GRPCNIOTransportHTTP2TransportServices",
                        package: "grpc-swift-nio-transport"),
                    .product(name: "SwiftProtobuf", package: "swift-protobuf"),
                    .product(name: "Kafka", package: "swift-kafka-client"),
                    .product(name: "Logging", package: "swift-log"),
                ]),
            .target(name: "RillIntelligence", dependencies: ["RillCore"]),
            .target(name: "RillProviders", dependencies: ["RillIntelligence", "RillCore"]),
            .testTarget(
                name: "RillIntelligenceTests", dependencies: ["RillIntelligence", "RillCore"]),
            .testTarget(
                name: "RillProvidersTests",
                dependencies: ["RillProviders", "RillIntelligence", "RillCore"]),
            .executableTarget(
                name: "Rill", dependencies: ["RillCore", "RillIntelligence", "RillProviders"],
                resources: [
                    .copy("Resources/Help.json"), .copy("Resources/Rill.icns"),
                    .copy("../../LICENSE"), .copy("../../THIRD_PARTY_NOTICES.txt"),
                ],
                linkerSettings: [
                    .unsafeFlags([
                        "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                    ])
                ]),
            .testTarget(name: "RillTests", dependencies: ["Rill", "RillCore"]),
            .target(
                name: "RillTransfer", linkerSettings: [.linkedLibrary("curl"), .linkedLibrary("z")]),
            .executableTarget(
                name: "RillCLI", dependencies: ["RillCore", "RillTransfer"],
                linkerSettings: [
                    .unsafeFlags([
                        "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                    ])
                ]),
            .target(
                name: "RillBrokerTestSupport", path: "Tests/BrokerSupport",
                publicHeadersPath: "include"
            ),
            .testTarget(
                name: "RillCoreTests",
                dependencies: [
                    "RillCore", "RillBrokerTestSupport",
                    .product(name: "Kafka", package: "swift-kafka-client"),
                    .product(name: "ZIPFoundation", package: "ZIPFoundation"),
                    .product(name: "SwiftProtobuf", package: "swift-protobuf"),
                    .product(name: "GRPCCore", package: "grpc-swift-2"),
                    .product(
                        name: "GRPCNIOTransportHTTP2TransportServices",
                        package: "grpc-swift-nio-transport"),
                ]),
        ]
    )
#else
    // Non-Apple builds expose only the shared read-only project commands for now.
    // Keep the macOS application and its native protocol dependencies out of this graph.
    let package = Package(
        name: "Rill",
        products: [.executable(name: "RillCLI", targets: ["RillCLI"])],
        targets: [
            .target(name: "RillCore", path: "Sources/RillCore/Project"),
            .executableTarget(
                name: "RillCLI", dependencies: ["RillCore"], path: "Sources/RillCLI/Project"),
        ])
#endif
