// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Mechmac",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Mechmac", targets: ["Mechmac"])
    ],
    targets: [
        .target(
            name: "RealtimeAudioCore",
            path: "Sources/RealtimeAudioCore",
            publicHeadersPath: "include",
            cSettings: [
                .unsafeFlags(["-O3", "-fno-math-errno"])
            ]
        ),
        .executableTarget(
            name: "Mechmac",
            dependencies: ["RealtimeAudioCore"],
            path: "Sources/Mechmac",
            resources: [
                .copy("Resources/SoundPacks")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Carbon")
            ]
        ),
        .testTarget(
            name: "MechmacTests",
            dependencies: ["Mechmac", "RealtimeAudioCore"],
            path: "Tests/MechmacTests"
        )
    ]
)
