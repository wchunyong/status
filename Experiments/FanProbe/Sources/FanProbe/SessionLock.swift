import Darwin
import FanLink
import Foundation

/// The worker owns this lock until it exits. A recovering supervisor must acquire it first.
enum SessionLock {
    struct InvalidMarker: Error {}
    static let path = "/private/var/run/com.wchunyong.status.fanlab.lock"

    static func withNew(path: String = path, _ body: (Int32) throws -> Void) throws {
        try withLock(path, recovering: false) { fd, marker in
            guard marker.isEmpty else { throw ProbeError("Previous handback unconfirmed") }
            try body(fd)
        }
    }

    static func recover(path: String = path, id: UUID?, restore: () throws -> Void) throws {
        try withLock(path, recovering: true) { fd, marker in
            guard !marker.isEmpty else { return }
            guard let text = String(bytes: marker, encoding: .utf8), let stored = UUID(uuidString: text),
                  id == nil || id == stored else { throw InvalidMarker() }
            try restore()
            try clear(fd)
        }
    }

    static func arm(_ fd: Int32, id: UUID) throws {
        let bytes = Array(id.uuidString.utf8)
        guard pwrite(fd, bytes, bytes.count, 0) == bytes.count else { throw ProbeError("Cannot arm recovery") }
    }

    static func clear(_ fd: Int32) throws {
        guard ftruncate(fd, 0) == 0 else { throw ProbeError("Cannot clear recovery marker") }
    }

    private static func withLock(_ path: String, recovering: Bool, body: (Int32, [UInt8]) throws -> Void) throws {
        let flags = O_RDWR | O_EXLOCK | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC
        for attempt in 0 ... (recovering ? 60 : 0) {
            let fd = open(path, flags | (recovering ? 0 : O_CREAT), 0o600)
            if fd < 0 {
                if recovering, errno == ENOENT { return }
                if recovering, errno == EWOULDBLOCK, attempt < 60 {
                    usleep(100_000)
                    continue
                }
                throw ProbeError("Session lock unavailable")
            }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_nlink == 1,
                  info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o077 == 0 else { throw InvalidMarker() }
            defer {
                if fstat(fd, &info) == 0, info.st_size == 0 { unlink(path) }
            }
            var data = [UInt8](repeating: 0, count: 37)
            let count = pread(fd, &data, data.count, 0)
            guard count >= 0 else { throw ProbeError("Cannot read marker") }
            return try body(fd, Array(data.prefix(count)))
        }
    }
}
