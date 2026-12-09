// swift-tools-version: 5.9
import PackageDescription

let package = Package(name: "APC64Overlay", platforms: [.macOS(.v13)], products: [.executable(name: "apc64-overlay", targets: ["APC64Overlay"])], targets: [.executableTarget(name: "APC64Overlay"), .testTarget(name: "APC64OverlayTests", dependencies: ["APC64Overlay"])])
