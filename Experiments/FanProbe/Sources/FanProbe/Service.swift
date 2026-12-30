import FanLink
import Foundation
import os

final class SessionGate: Sendable {
    private let busy = OSAllocatedUnfairLock(initialState: false)

    func begin() -> Bool {
        busy.withLock {
            guard !$0 else { return false }
            $0 = true
            return true
        }
    }

    func end() {
        busy.withLock { $0 = false }
    }
}

final class FanDaemon: NSObject, NSXPCListenerDelegate, FanService, Sendable {
    private let gate = SessionGate()
    private let requirement: String

    override init() {
        requirement = (try? FanIdentity.requirement(for: FanIdentity.app)) ?? ""
        super.init()
    }

    func listener(_: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        var console = stat()
        guard !requirement.isEmpty, stat("/dev/console", &console) == 0, console.st_uid != 0,
              console.st_uid == connection.effectiveUserIdentifier else { return false }
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = NSXPCInterface(with: FanService.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func exitWhenIdle() {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) { [gate] in
            if gate.begin() { exit(0) }
        }
    }

    func run(low: Int, high: Int, channel: FileHandle, reply: @escaping @Sendable (Bool) -> Void) {
        guard gate.begin() else { return reply(false) }
        DispatchQueue.global(qos: .utility).async { [self] in
            defer { gate.end() }
            do {
                try runGuard(channel: channel, low: low, high: high)
                reply(true)
            } catch {
                FileHandle.standardError.write(Data("\(error)\n".utf8))
                reply(false)
            }
            exitWhenIdle()
        }
    }
}

func serve() throws -> Never {
    try restorePending(nil)
    let daemon = FanDaemon()
    let listener = NSXPCListener(machServiceName: FanIdentity.helper)
    listener.delegate = daemon
    listener.resume()
    daemon.exitWhenIdle()
    withExtendedLifetime((listener, daemon)) { dispatchMain() }
}
