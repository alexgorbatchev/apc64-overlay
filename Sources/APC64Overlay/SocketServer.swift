import Foundation

enum RuntimePaths {
    static func directory() -> URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("APC64Overlay/runtime", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        chmod(url.path, 0o700)
        return url
    }

    /// Cached official user guide and page renders (never inside the repository). Created on
    /// first install, not here.
    static func manualDirectory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("APC64Overlay/manual", isDirectory: true)
    }

    static func backupsDirectory() -> URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("APC64Overlay/backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        chmod(url.path, 0o700)
        return url
    }
}

final class SocketStreamClient: @unchecked Sendable {
    let id = UUID()
    private let fd: Int32
    private let lock = NSLock()
    private var closed = false
    let maxEvents: Int?
    private var sentCount = 0

    init(fd: Int32, maxEvents: Int? = nil) {
        self.fd = fd
        self.maxEvents = maxEvents
    }

    /// Sends one NDJSON line. Returns false if the client disconnected or reached maxEvents.
    func sendLine(_ line: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return false }

        let payload = Array((line + "\n").utf8)
        var sent = 0
        while sent < payload.count {
            let written = payload.withUnsafeBytes { raw -> Int in
                write(fd, raw.baseAddress!.advanced(by: sent), payload.count - sent)
            }
            if written <= 0 {
                closeLocked()
                return false
            }
            sent += written
        }

        sentCount += 1
        if let maxEvents, sentCount >= maxEvents {
            closeLocked()
            return false
        }
        return true
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        closeLocked()
    }

    private func closeLocked() {
        guard !closed else { return }
        closed = true
        Darwin.close(fd)
    }
}

enum SocketReply {
    case once(Response)
    case stream(initialLines: [String], maxEvents: Int?, attach: @MainActor @Sendable (SocketStreamClient) -> Void)
}

final class SocketServer {
    let path: URL
    private let handler: (String) async -> SocketReply
    private var fd: Int32 = -1

    init(path: URL, handler: @escaping (String) async -> SocketReply) {
        self.path = path
        self.handler = handler
    }

    func start() {
        signal(SIGPIPE, SIG_IGN)
        recoverStaleSocket()
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        path.path.withCString { p in
            withUnsafeMutableBytes(of: &address.sun_path) {
                $0.copyBytes(from: UnsafeRawBufferPointer(start: p, count: min(path.path.utf8.count + 1, $0.count)))
            }
        }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            close(fd)
            fd = -1
            return
        }
        chmod(path.path, 0o600)
        listen(fd, 16)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.loop()
        }
    }

    func stop() {
        if fd >= 0 {
            close(fd)
            fd = -1
        }
        try? FileManager.default.removeItem(at: path)
    }

    private func recoverStaleSocket() {
        guard FileManager.default.fileExists(atPath: path.path) else { return }
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        guard probe >= 0 else { return }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        path.path.withCString { p in
            withUnsafeMutableBytes(of: &address.sun_path) {
                $0.copyBytes(from: UnsafeRawBufferPointer(start: p, count: min(path.path.utf8.count + 1, $0.count)))
            }
        }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(probe, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        close(probe)
        if result != 0 {
            try? FileManager.default.removeItem(at: path)
        }
    }

    private func loop() {
        while fd >= 0 {
            let client = accept(fd, nil, nil)
            if client >= 0 {
                handle(client)
            }
        }
    }

    private func handle(_ client: Int32) {
        var bytes = [UInt8]()
        var chunk = [UInt8](repeating: 0, count: 1024)
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        while bytes.count < 65536 {
            let count = read(client, &chunk, chunk.count)
            if count <= 0 { break }
            bytes.append(contentsOf: chunk[..<count])
            if bytes.contains(10) { break }
        }

        let line = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let reply = await handler(line)
            switch reply {
            case .once(let response):
                let payload = Array((response.text() + "\n").utf8)
                var sent = 0
                while sent < payload.count {
                    let written = payload.withUnsafeBytes { raw -> Int in
                        write(client, raw.baseAddress!.advanced(by: sent), payload.count - sent)
                    }
                    if written <= 0 { break }
                    sent += written
                }
                close(client)
            case .stream(let initialLines, let maxEvents, let attach):
                let streamClient = SocketStreamClient(fd: client, maxEvents: maxEvents)
                var alive = true
                for line in initialLines {
                    if !streamClient.sendLine(line) {
                        alive = false
                        break
                    }
                }
                if alive {
                    await attach(streamClient)
                }
            }
        }
    }
}
