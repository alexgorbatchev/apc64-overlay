import Foundation
import OverlayCore

/// Carries data over from the app's former name, APC64 Overlay: the Application Support folder
/// (cached manuals, SysEx backups, runtime socket) and the XDG state folder (window layout,
/// manual pages, active device). Runs once at app launch; a folder that already exists under
/// the new name is never overwritten.
enum LegacyMigration {
    static let legacyApplicationSupportName = "APC64Overlay"
    static let legacyStateName = "apc64-overlay"

    static func run(
        applicationSupport: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
        stateFile: URL = UIStateStore.defaultURL()
    ) {
        let newState = stateFile.deletingLastPathComponent()
        let moves = [
            (applicationSupport.appendingPathComponent(legacyApplicationSupportName, isDirectory: true),
             applicationSupport.appendingPathComponent(RuntimePaths.applicationSupportName, isDirectory: true)),
            (newState.deletingLastPathComponent().appendingPathComponent(legacyStateName, isDirectory: true), newState),
        ]
        for (old, new) in moves {
            _ = moveIfNeeded(from: old, to: new)
        }
    }

    /// Moves `old` to `new` when only the old folder exists. Returns whether it moved.
    @discardableResult
    static func moveIfNeeded(from old: URL, to new: URL, fileManager: FileManager = .default) -> Bool {
        guard fileManager.fileExists(atPath: old.path), !fileManager.fileExists(atPath: new.path) else { return false }
        do {
            try fileManager.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.moveItem(at: old, to: new)
            return true
        } catch {
            fputs("padcoach: cannot move \(old.path) to \(new.path): \(error.localizedDescription)\n", stderr)
            return false
        }
    }
}
