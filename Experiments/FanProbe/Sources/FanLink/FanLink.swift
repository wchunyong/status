import Darwin
import Foundation

public struct FanSnapshot: Sendable {
    public let mean: Float
    public let rpm: Float
    public let target: Float
}

/// A private local stream. The unprivileged endpoint can only renew or close.
/// The descriptor is immutable. Cancellation uses shutdown, never close from a second thread.
public final class FanLink: Sendable {
    public enum Failure: Error { case disconnected }
    private let fd: Int32
    private static let size = MemoryLayout<FanSnapshot>.size
    private let boundPath: String?

    private init(fd: Int32, path: String? = nil) {
        self.fd = fd
        boundPath = path
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout.size(ofValue: on)))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    }

    public convenience init(listen id: UUID) throws {
        try self.init(id, server: true)
    }

    public convenience init(connect id: UUID) throws {
        try self.init(id, server: false)
    }

    private convenience init(_ id: UUID, server: Bool) throws {
        let path = "/private/tmp/status-fan-" + id.uuidString
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        address.sun_len = UInt8(size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let sock = socket(AF_UNIX, SOCK_STREAM, 0)
        guard sock >= 0 else { throw Failure.disconnected }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                server ? Darwin.bind(sock, $0, size) : Darwin.connect(sock, $0, size)
            }
        }
        guard result == 0 else {
            close(sock)
            throw Failure.disconnected
        }
        self.init(fd: sock, path: server ? path : nil)
        if server, chmod(path, 0o600) != 0 || Darwin.listen(sock, 1) != 0 { throw Failure.disconnected }
    }

    deinit {
        close(fd)
        if let boundPath { unlink(boundPath) }
    }

    public func stop() {
        shutdown(fd, SHUT_RDWR)
    }

    public func acceptClient(uid: uid_t = 0) throws -> FanLink {
        try ready(90000)
        let peer = accept(fd, nil, nil)
        guard peer >= 0 else { throw Failure.disconnected }
        let connection = FanLink(fd: peer)
        var user: uid_t = 0
        var group: gid_t = 0
        guard getpeereid(peer, &user, &group) == 0, user == uid else { throw Failure.disconnected }
        // The connected stream survives unlink, including a later SIGKILL of Status.
        if let boundPath, unlink(boundPath) != 0 { throw Failure.disconnected }
        return connection
    }

    private func ready(_ ms: Int32) throws {
        var input = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&input, 1, ms) == 1, input.revents == POLLIN else { throw Failure.disconnected }
    }

    public func waitForNextTick() throws {
        var input = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&input, 1, 2000) == 0 else { throw Failure.disconnected }
    }

    public func sendSample(mean: Float, rpm: Float, target: Float) throws {
        var data = FanSnapshot(mean: mean, rpm: rpm, target: target)
        guard send(fd, &data, Self.size, MSG_DONTWAIT) == Self.size else { throw Failure.disconnected }
    }

    public func receiveSample() throws -> FanSnapshot {
        var data = FanSnapshot(mean: 0, rpm: 0, target: 0)
        try ready(6000)
        guard recv(fd, &data, Self.size, MSG_DONTWAIT) == Self.size else { throw Failure.disconnected }
        return data
    }

    public func renew() throws {
        var value: UInt8 = 1
        guard send(fd, &value, 1, MSG_DONTWAIT) == 1 else { throw Failure.disconnected }
    }

    public func expectRenewal() throws {
        try ready(1400)
        var value: UInt8 = 0
        guard recv(fd, &value, 1, MSG_DONTWAIT) == 1, value == 1 else { throw Failure.disconnected }
    }
}
