import Darwin
import Foundation

/// The guard and worker share one locked file description. Only the session
/// that armed the fan can clean it up if both processes die before disarming.
enum SessionLock {
    static let path = "/private/var/run/status-fan-lab.lock"

    static func withNew(path: String = path, _ body: (Int32) throws -> Void) throws {
        try withLock(path, recovering: false) { fd, marker in
            guard marker.isEmpty else { throw ProbeError("Previous handback unconfirmed") }
            try body(fd)
        }
    }

    static func recover(path: String = path, id: UUID, restore: () throws -> Void) throws {
        try withLock(path, recovering: true) { fd, marker in
            guard !marker.isEmpty else { return }
            guard marker == Array(id.uuidString.utf8) else { throw ProbeError("Different session") }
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
                  info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o077 == 0 else { throw ProbeError("Unsafe lock") }
            defer {
                if fstat(fd, &info) == 0, info.st_size == 0 { unlink(path) }
            }
            var data = [UInt8](repeating: 0, count: 37)
            let count = pread(fd, &data, data.count, 0)
            guard count >= 0 else { throw ProbeError("Cannot read marker") }
            return try body(fd, Array(data.prefix(count)))
        }
    }

    static func validateWorker() throws {
        var file = stat()
        var expected = stat()
        guard fstat(STDIN_FILENO, &file) == 0, lstat(path, &expected) == 0,
              file.st_dev == expected.st_dev, file.st_ino == expected.st_ino,
              file.st_mode & S_IFMT == S_IFREG, file.st_uid == 0, file.st_size == 0
        else { throw ProbeError("Missing guard lock") }
    }
}
