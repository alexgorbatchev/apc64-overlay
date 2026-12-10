import XCTest
@testable import PadCoach

final class LegacyMigrationTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("padcoach-migration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func read(_ url: URL) throws -> String {
        String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    func testMovesFormerApplicationSupportAndStateFolders() throws {
        let support = root.appendingPathComponent("Application Support", isDirectory: true)
        let stateBase = root.appendingPathComponent("state", isDirectory: true)
        try write("pdf", to: support.appendingPathComponent("APC64Overlay/manual/guide.pdf"))
        try write("{}", to: stateBase.appendingPathComponent("apc64-overlay/ui-state.json"))

        LegacyMigration.run(applicationSupport: support, stateFile: stateBase.appendingPathComponent("padcoach/ui-state.json"))

        XCTAssertEqual(try read(support.appendingPathComponent("PadCoach/manual/guide.pdf")), "pdf")
        XCTAssertEqual(try read(stateBase.appendingPathComponent("padcoach/ui-state.json")), "{}")
        XCTAssertFalse(FileManager.default.fileExists(atPath: support.appendingPathComponent("APC64Overlay").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateBase.appendingPathComponent("apc64-overlay").path))
    }

    func testKeepsExistingNewFolderAndLeavesOldOneInPlace() throws {
        let old = root.appendingPathComponent("old", isDirectory: true)
        let new = root.appendingPathComponent("new", isDirectory: true)
        try write("old", to: old.appendingPathComponent("ui-state.json"))
        try write("new", to: new.appendingPathComponent("ui-state.json"))

        XCTAssertFalse(LegacyMigration.moveIfNeeded(from: old, to: new))
        XCTAssertEqual(try read(new.appendingPathComponent("ui-state.json")), "new")
        XCTAssertEqual(try read(old.appendingPathComponent("ui-state.json")), "old")
    }

    func testDoesNothingWithoutFormerFolder() {
        XCTAssertFalse(LegacyMigration.moveIfNeeded(from: root.appendingPathComponent("missing"), to: root.appendingPathComponent("new")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("new").path))
    }
}
