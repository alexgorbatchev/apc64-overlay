// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "APC64Overlay",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "apc64-overlay", targets: ["APC64Overlay"]),
    ],
    targets: [
        // Device-neutral building blocks: CLI socket plumbing, MIDI framing and ports, guided
        // steps, chord analysis, light mirroring, the screen pointer, the manual viewer and
        // persisted layout state.
        .target(name: "OverlayCore"),
        // Akai APC64: palette, protocol, faceplate geometry and artwork, control catalog.
        .target(
            name: "APC64Kit",
            dependencies: ["OverlayCore"],
            resources: [.process("Resources")]
        ),
        // Novation Launchpad Pro [MK3]: control map, protocol, palette, faceplate geometry, catalog.
        .target(
            name: "LaunchpadKit",
            dependencies: ["OverlayCore"]
        ),
        .executableTarget(
            name: "APC64Overlay",
            dependencies: ["OverlayCore", "APC64Kit", "LaunchpadKit"]
        ),
        .testTarget(
            name: "APC64OverlayTests",
            dependencies: ["APC64Overlay", "OverlayCore", "APC64Kit", "LaunchpadKit"]
        ),
    ]
)
