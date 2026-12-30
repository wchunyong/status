#if FAN_LAB
    import FanLink
    import Foundation
    import os
    import XPC

    /// Enqueue at most one main-actor update. If the UI stops consuming
    /// samples for three more ticks, the client must stop renewing the lease.
    final class FanDelivery: Sendable {
        enum Action { case deliver, skip, stop }
        private let pending = OSAllocatedUnfairLock(initialState: 0)
        func next() -> Action {
            pending.withLock { count in
                count += 1
                return count == 1 ? .deliver : count <= 3 ? .skip : .stop
            }
        }

        func received() {
            pending.withLock { $0 = 0 }
        }
    }

    /// One XPC request per session. The worker gets a private socket, never a filesystem path.
    final class FanLauncher: Sendable {
        private let client: FanLink
        private let endpoint: FileHandle
        private let nextRPM = OSAllocatedUnfairLock<Int?>(initialState: nil)
        private let result = OSAllocatedUnfairLock<Bool?>(initialState: nil)
        private let done = DispatchSemaphore(value: 0)

        init() throws {
            (client, endpoint) = try FanLink.pair()
        }

        func updateFixedRPM(_ rpm: Int) {
            nextRPM.withLock { $0 = rpm }
        }

        func stop() {
            client.stop()
        }

        private func finish(_ confirmed: Bool) {
            result.withLock {
                guard $0 == nil else { return }
                $0 = confirmed
                client.stop()
                done.signal()
            }
        }

        /// Called off the main actor. UI rendering can never delay a renewal.
        func run(low: Int, high: Int, fixedRPM: Int = 0, update: @escaping @MainActor @Sendable (FanSnapshot) -> Void) -> Bool {
            guard let requirement = try? FanIdentity.requirement(for: FanIdentity.helper) else { return false }
            let flags = UInt64(XPC_CONNECTION_MACH_SERVICE_PRIVILEGED)
            let connection = xpc_connection_create_mach_service(FanIdentity.helper, nil, flags)
            xpc_connection_set_event_handler(connection) { [weak self] event in
                if xpc_get_type(event) == XPC_TYPE_ERROR { self?.finish(false) }
            }
            xpc_connection_activate(connection)
            defer { xpc_connection_cancel(connection) }
            let message = FanRequest.message(low: low, high: high, fixedRPM: fixedRPM, channel: endpoint)
            xpc_connection_send_message_with_reply(connection, message, nil) { [weak self] reply in
                let trusted = FanIdentity.accepts(reply, requirement: requirement)
                self?.finish(trusted && xpc_dictionary_get_bool(reply, "confirmed"))
            }
            let delivery = FanDelivery()
            while let sample = try? client.receiveSample() {
                let action = delivery.next()
                let adjustment = nextRPM.withLock { value in
                    defer { value = nil }
                    return value
                }
                guard action != .stop, (try? client.renew(fixedRPM: adjustment)) != nil else { break }
                if action == .deliver {
                    Task { @MainActor in
                        update(sample)
                        delivery.received()
                    }
                }
            }
            stop()
            guard done.wait(timeout: .now() + 7) == .success else { return false }
            return result.withLock { $0 == true }
        }
    }
#endif
