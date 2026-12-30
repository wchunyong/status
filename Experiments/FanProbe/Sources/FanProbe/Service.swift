import FanLink
import Foundation
import os
import XPC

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

final class FanDaemon: Sendable {
    private let gate = SessionGate()
    private let requirement = (try? FanIdentity.requirement(for: FanIdentity.app)) ?? ""

    func accept(_ peer: xpc_object_t) {
        guard xpc_get_type(peer) == XPC_TYPE_CONNECTION else { return }
        xpc_connection_set_event_handler(peer) { [self] message in
            guard xpc_get_type(message) == XPC_TYPE_DICTIONARY,
                  let sender = xpc_dictionary_get_remote_connection(message),
                  let reply = xpc_dictionary_create_reply(message) else { return }
            var console = stat()
            guard stat("/dev/console", &console) == 0, console.st_uid != 0,
                  xpc_connection_get_euid(sender) == console.st_uid,
                  FanIdentity.accepts(message, requirement: requirement),
                  let request = FanRequest(message)
            else {
                xpc_connection_cancel(sender)
                return
            }
            // The mutable XPC dictionary belongs exclusively to the single completion.
            let response = OSAllocatedUnfairLock(uncheckedState: (sender, reply))
            run(request) { confirmed in
                response.withLockUnchecked { pair in
                    xpc_dictionary_set_bool(pair.1, "confirmed", confirmed)
                    xpc_connection_send_message(pair.0, pair.1)
                }
            }
        }
        xpc_connection_activate(peer)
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

    private func run(_ request: FanRequest, reply: @escaping @Sendable (Bool) -> Void) {
        let link = request.link
        guard gate.begin(link) else { return reply(false) }
        DispatchQueue.global(qos: .utility).async { [self] in
            let id = UUID()
            do {
                try runWorker(id: id, link: link, low: request.low, high: request.high, fixedRPM: request.fixedRPM)
                reply(true)
            } catch {
                #if FAN_QUALIFICATION
                    Logger(subsystem: FanIdentity.helper, category: "session")
                        .error("Session stopped: \(String(describing: error))")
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
    let listener = xpc_connection_create_mach_service(FanIdentity.helper, nil, UInt64(XPC_CONNECTION_MACH_SERVICE_LISTENER))
    xpc_connection_set_event_handler(listener) { daemon.accept($0) }
    xpc_connection_activate(listener)
    withExtendedLifetime((listener, daemon, termination)) { dispatchMain() }
}
