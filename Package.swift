// swift-tools-version: 6.1
import PackageDescription

let linuxSwiftSettings: [SwiftSetting] = [
    .unsafeFlags(
        [
            "-cross-module-optimization",
            "-whole-module-optimization",
            "-Osize",
        ], .when(platforms: [.linux], configuration: .release))
]

let linuxLinkerSettings: [LinkerSetting] = [
    .unsafeFlags(
        [
            "-Xlinker", "-z", "-Xlinker", "relro",
            "-Xlinker", "-z", "-Xlinker", "now",
        ], .when(platforms: [.linux]))
]

let strict: [SwiftSetting] = [.swiftLanguageMode(.v6)]
let cliSwiftSettings: [SwiftSetting] = strict + linuxSwiftSettings

let package = Package(
    name: "CodingAgentKit",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(name: "CodingAgentKit", targets: ["CodingAgentKit"]),
        .library(name: "AgentCore", targets: ["AgentCore"]),
        .library(name: "BridgeKit", targets: ["BridgeKit"]),
        .library(name: "TranscriptKit", targets: ["TranscriptKit"]),
        .library(name: "LocalKit", targets: ["LocalKit"]),
        .library(name: "FormerServerKit", targets: ["FormerServerKit"]),
        .library(name: "DelegateKit", targets: ["DelegateKit"]),
        .library(name: "PreviewKit", targets: ["PreviewKit"]),
        .library(name: "VoiceKit", targets: ["VoiceKit"]),
        .library(name: "SetupKit", targets: ["SetupKit"]),
        .library(name: "PairingKit", targets: ["PairingKit"]),
        .library(name: "TerminalWire", targets: ["TerminalWire"]),
        .library(name: "TerminalHost", targets: ["TerminalHost"]),
        .library(name: "AgentTestSupport", targets: ["AgentTestSupport"]),
        .library(name: "CodingAgentKitApple", targets: ["CodingAgentKitApple"]),
        .executable(name: "codeagent", targets: ["CodeAgentCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swift-server/async-http-client.git", from: "1.35.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.104.0"),
        .package(url: "https://github.com/apple/swift-nio-ssl.git", from: "2.37.5"),
        .package(url: "https://github.com/apple/swift-log.git", from: "1.5.0"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
        .package(url: "https://github.com/apple/swift-docc-plugin.git", from: "1.3.0"),
    ],
    targets: [
        .target(
            name: "TerminalWire",
            swiftSettings: strict
        ),
        .target(
            name: "TerminalHost",
            dependencies: ["TerminalWire"],
            swiftSettings: strict
        ),
        .target(
            name: "AgentCore",
            dependencies: [
                "TerminalWire",
                .product(
                    name: "AsyncHTTPClient", package: "async-http-client",
                    condition: .when(platforms: [.linux])),
                .product(name: "Logging", package: "swift-log"),
            ],
            resources: [.process("Resources")],
            swiftSettings: strict
        ),
        .target(
            name: "FormerServerKit",
            dependencies: [
                "AgentCore",
                .product(
                    name: "NIOCore", package: "swift-nio", condition: .when(platforms: [.linux])),
                .product(
                    name: "NIOHTTP1", package: "swift-nio", condition: .when(platforms: [.linux])),
                .product(
                    name: "NIOPosix", package: "swift-nio", condition: .when(platforms: [.linux])),
                .product(
                    name: "NIOWebSocket", package: "swift-nio", condition: .when(platforms: [.linux])),
                .product(
                    name: "NIOSSL", package: "swift-nio-ssl", condition: .when(platforms: [.linux])),
            ],
            swiftSettings: strict
        ),
        .target(
            name: "BridgeKit",
            dependencies: ["AgentCore"],
            swiftSettings: strict
        ),
        .target(
            name: "TranscriptKit",
            swiftSettings: strict
        ),
        .target(
            name: "LocalKit",
            dependencies: ["AgentCore", "BridgeKit", "TranscriptKit"],
            swiftSettings: strict
        ),
        .target(
            name: "DelegateKit",
            dependencies: ["AgentCore"],
            swiftSettings: strict
        ),
        .target(
            name: "PreviewKit",
            dependencies: ["AgentCore"],
            swiftSettings: strict
        ),
        .target(
            name: "VoiceKit",
            swiftSettings: strict
        ),
        .target(
            name: "SetupKit",
            swiftSettings: strict
        ),
        .target(
            name: "PairingKit",
            swiftSettings: strict
        ),
        .target(
            name: "CodingAgentKit",
            dependencies: [
                "AgentCore", "BridgeKit", "FormerServerKit", "DelegateKit", "PreviewKit", "VoiceKit", "SetupKit",
                "PairingKit",
            ],
            swiftSettings: strict
        ),
        .target(
            name: "AgentTestSupport",
            dependencies: ["AgentCore", "BridgeKit"],
            swiftSettings: strict
        ),
        .target(
            name: "CodingAgentKitApple",
            dependencies: ["AgentCore", "BridgeKit", "FormerServerKit"],
            swiftSettings: strict
        ),
        .executableTarget(
            name: "CodeAgentCLI",
            dependencies: [
                "CodingAgentKit",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            swiftSettings: cliSwiftSettings,
            linkerSettings: linuxLinkerSettings
        ),
        .testTarget(
            name: "TerminalHostTests",
            dependencies: ["TerminalHost", "TerminalWire"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "AgentCoreTests",
            dependencies: ["AgentCore", "AgentTestSupport"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "FormerServerKitTests",
            dependencies: [
                "FormerServerKit",
                .product(
                    name: "NIOEmbedded", package: "swift-nio", condition: .when(platforms: [.linux])),
                .product(
                    name: "NIOPosix", package: "swift-nio", condition: .when(platforms: [.linux])),
                .product(
                    name: "NIOWebSocket", package: "swift-nio", condition: .when(platforms: [.linux])),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "BridgeKitTests",
            dependencies: ["BridgeKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "TranscriptKitTests",
            dependencies: ["TranscriptKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "LocalKitTests",
            dependencies: ["LocalKit", "TranscriptKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "CodingAgentKitAppleTests",
            dependencies: ["CodingAgentKitApple"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "DelegateKitTests",
            dependencies: ["DelegateKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SetupKitTests",
            dependencies: ["SetupKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "PairingKitTests",
            dependencies: ["PairingKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "VoiceKitTests",
            dependencies: ["VoiceKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "PreviewKitTests",
            dependencies: ["PreviewKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
