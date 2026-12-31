// swift-tools-version: 6.2
// Xiaomai public build, 2026-12-31.
import PackageDescription

let package = Package(
    name: "Xiaomai",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "RemoteMic",
            dependencies: [
                "AudioExceptionGuard", "AppleRemoteSupport", "AppleRemoteAudioCore",
                "AppleRemoteHCIProtocol", "AppleRemotePacketLogger", "SayAllMCPKit",
                "SayAllMacRemoteCore", "SayAllMacRemoteUI"
            ],
            swiftSettings: [.define("XIAOMAI")],
            linkerSettings: [.linkedFramework("Network")]
        ),
        .target(name: "AudioExceptionGuard", publicHeadersPath: "include"),
        .target(name: "AppleRemoteSupport", publicHeadersPath: "include",
                linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]),
        .target(name: "AppleRemoteAudioCore"),
        .target(name: "AppleRemoteHCIProtocol"),
        .target(name: "AppleRemotePacketLogger",
                dependencies: ["AppleRemoteAudioCore", "AppleRemoteHCIProtocol"],
                path: "Sources/AppleRemoteAudioCapture", sources: ["SayAllBTPacketLoggerClient.swift"],
                linkerSettings: [.linkedFramework("Security")]),
        .target(name: "SayAllMCPKit"),
        .target(name: "SayAllMacRemoteCore", path: "Sources/PublicRemoteCompatibility/Core"),
        .target(name: "SayAllMacRemoteUI", dependencies: ["SayAllMacRemoteCore"],
                path: "Sources/PublicRemoteCompatibility/UI"),
        .testTarget(name: "XiaomaiTests", dependencies: ["RemoteMic"], path: "Tests",
                    sources: ["RemoteMicTests/TestUserDefaults.swift", "XiaomaiTests/RoomTests.swift",
                              "RemoteMicTests/RemoteButtonGestureRecognizerTests.swift",
                              "RemoteMicTests/RemoteButtonInteractionTests.swift"])
    ],
    swiftLanguageModes: [.v5]
)
