import XCTest
@testable import OverlayCore
@testable import PadCoach

final class PackagingTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("padcoach-packaging-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// Lays out a minimal PadCoach.app with an executable and Info.plist version.
    private func makeApp(version: String) throws -> URL {
        let app = root.appendingPathComponent("PadCoach.app", isDirectory: true)
        let macOS = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": "test.padcoach.\(UUID().uuidString)", "CFBundleExecutable": "padcoach", "CFBundleShortVersionString": version]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        let executable = macOS.appendingPathComponent("padcoach")
        try Data("#!/bin/sh\n".utf8).write(to: executable)
        return executable
    }

    func testFindsAppThroughSymlinkedCommand() throws {
        let executable = try makeApp(version: "1.2.3")
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let link = bin.appendingPathComponent("padcoach")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: executable)

        let bundle = try XCTUnwrap(PackagedApp.bundle(containing: link))
        XCTAssertEqual(bundle.bundleURL.lastPathComponent, "PadCoach.app")
        XCTAssertEqual(AppVersion.version(from: bundle.infoDictionary), "1.2.3")
    }

    func testBareExecutableIsNotAnApp() {
        XCTAssertNil(PackagedApp.bundle(containing: root.appendingPathComponent("debug/padcoach")))
        XCTAssertNil(PackagedApp.bundle(containing: nil))
    }

    func testVersionFallsBackToDev() {
        XCTAssertEqual(AppVersion.version(from: nil), "dev")
        XCTAssertEqual(AppVersion.version(from: ["CFBundleShortVersionString": ""]), "dev")
    }
}
