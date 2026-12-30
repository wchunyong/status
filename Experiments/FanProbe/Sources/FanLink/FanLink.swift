import Darwin
import Foundation

public struct FanSnapshot: Sendable {
    public let mean: Float
    public let rpm: Float
    public let target: Float
}

/// A private local stream. Only a fixed-speed session accepts a bounded adjustment on renewal.
/// The descriptor is immutable. Cancellation uses shutdown, never close from a second thread.
public final class FanLink: Sendable {
    public enum Failure: Error { case disconnected }
    private let fd: Int32
    private static let size = MemoryLayout<FanSnapshot>.size
    private let channel: FileHandle

    public init(channel: FileHandle) throws {
        let fd = channel.fileDescriptor
        var addr = sockaddr()
        var size = socklen_t(MemoryLayout<sockaddr>.size)
        var on: Int32 = 1
        guard getpeername(fd, &addr, &size) == 0, addr.sa_family == AF_UNIX,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout.size(ofValue: on))) == 0
        else { throw Failure.disconnected }
        self.channel = channel
        self.fd = fd
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    }

    /// XPC transfers one endpoint. No pathname, listener or connect race.
    public static func pair() throws -> (FanLink, FileHandle) {
        var sockets: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0 else { throw Failure.disconnected }
        let client = FileHandle(fileDescriptor: sockets[0], closeOnDealloc: true)
        let worker = FileHandle(fileDescriptor: sockets[1], closeOnDealloc: true)
        _ = fcntl(sockets[1], F_SETFD, FD_CLOEXEC)
        return try (FanLink(channel: client), worker)
    }

    public func stop() {
        shutdown(fd, SHUT_RDWR)
    }

    private func ready(_ ms: Int32) throws {
        var input = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&input, 1, ms) == 1, input.revents == POLLIN else { throw Failure.disconnected }
    }

    public func waitForNextTick(milliseconds: Int32) throws {
        var input = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard (1 ... 2000).contains(milliseconds), poll(&input, 1, milliseconds) == 0 else { throw Failure.disconnected }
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

    /// Keep the one-byte heartbeat. 1 = unchanged, 2...25 = one of 24 validated fixed targets.
    public func renew(fixedRPM: Int? = nil) throws {
        var value: UInt8 = 1
        if let fixedRPM {
            guard (1350 ... 2500).contains(fixedRPM), fixedRPM.isMultiple(of: 50) else { throw Failure.disconnected }
            value = UInt8(2 + (fixedRPM - 1350) / 50)
        }
        guard send(fd, &value, 1, MSG_DONTWAIT) == 1 else { throw Failure.disconnected }
    }

    public func pulse(timeout: Int32 = 750) throws {
        try renew()
        try expectRenewal(timeout: timeout)
    }

    public func expectRenewal(timeout: Int32 = 1400) throws {
        guard try clientRenewal(timeout: timeout) == nil else { throw Failure.disconnected }
    }

    public func clientRenewal(timeout: Int32 = 1400) throws -> Int? {
        try ready(timeout)
        var value: UInt8 = 0
        guard recv(fd, &value, 1, MSG_DONTWAIT) == 1, (1 ... 25).contains(value) else { throw Failure.disconnected }
        return value == 1 ? nil : 1350 + (Int(value) - 2) * 50
    }
}
