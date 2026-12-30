import FanLink
import Foundation
import os

final class SessionGate: Sendable {
    private struct State {
        var channel: FanLink?
        var stopping = false
        var generation = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func begin(_ channel: FanLink) -> Bool {
        state.withLock {
            guard $0.channel == nil, !$0.stopping else { return false }
            $0.channel = channel
            $0.generation += 1
            return true
        }
    }

    func end() -> Bool {
        state.withLock {
            $0.channel = nil
            return $0.stopping
        }
    }

    func stop() -> Bool {
        state.withLock {
            $0.stopping = true
            $0.channel?.stop()
            return $0.channel == nil
        }
    }

    var generation: Int {
        state.withLock { $0.generation }
    }

    func expire(_ generation: Int) -> Bool {
        state.withLock {
            guard generation == $0.generation, $0.channel == nil else { return false }
            $0.stopping = true
            return true
        }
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

    func terminate() {
        if gate.stop() { exit(0) }
    }

    func exitWhenIdle() {
        let generation = gate.generation
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) { [gate] in
            if gate.expire(generation) { exit(0) }
        }
    }

    func run(low: Int, high: Int, channel: FileHandle, reply: @escaping @Sendable (Bool) -> Void) {
        guard let link = try? FanLink(channel: channel), gate.begin(link) else { return reply(false) }
        #if FAN_QUALIFICATION
            Logger(subsystem: FanIdentity.helper, category: "session")
                .notice("Relative launch argument: \(!CommandLine.arguments[0].hasPrefix("/"), privacy: .public)")
        #endif
        DispatchQueue.global(qos: .utility).async { [self] in
            let id = UUID()
            do {
                try runWorker(id: id, link: link, low: low, high: high)
                reply(true)
            } catch {
                #if FAN_QUALIFICATION
                    Logger(subsystem: FanIdentity.helper, category: "session")
                        .error("Session stopped: \(String(describing: error), privacy: .public)")
                #endif
                FileHandle.standardError.write(Data("\(error)\n".utf8))
                do {
                    try restorePending(id)
                } catch {
                    // Leave the marker intact and ask launchd to retry in a fresh process.
                    exit(1)
                }
                reply(false)
            }
            if gate.end() { exit(0) }
            exitWhenIdle()
        }
    }
}

func serve() throws -> Never {
    signal(SIGTERM, SIG_IGN)
    try restorePending(nil)
    let daemon = FanDaemon()
    let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global(qos: .utility))
    termination.setEventHandler { daemon.terminate() }
    termination.resume()
    let listener = NSXPCListener(machServiceName: FanIdentity.helper)
    listener.delegate = daemon
    listener.resume()
    daemon.exitWhenIdle()
    withExtendedLifetime((listener, daemon, termination)) { dispatchMain() }
}
