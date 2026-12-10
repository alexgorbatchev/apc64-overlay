import Foundation

/// The app's private data folders under Application Support.
enum RuntimePaths {
    static let applicationSupportName = "PadCoach"

    static func directory() -> URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(applicationSupportName)/runtime", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        chmod(url.path, 0o700)
        return url
    }

    /// Cached official user guide and page renders (never inside the repository). Created on
    /// first install, not here.
    static func manualDirectory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(applicationSupportName)/manual", isDirectory: true)
    }

    static func backupsDirectory() -> URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(applicationSupportName)/backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        chmod(url.path, 0o700)
        return url
    }
}
