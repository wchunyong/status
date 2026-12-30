#if FAN_LAB
    import FanLink
    import Foundation
    import os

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
            let connection = NSXPCConnection(machServiceName: FanIdentity.helper, options: .privileged)
            connection.setCodeSigningRequirement(requirement)
            connection.remoteObjectInterface = NSXPCInterface(with: FanService.self)
            connection.interruptionHandler = { [weak self] in self?.finish(false) }
            connection.invalidationHandler = { [weak self] in self?.finish(false) }
            connection.resume()
            defer { connection.invalidate() }
            let proxy = connection.remoteObjectProxyWithErrorHandler { [weak self] _ in self?.finish(false) }
            guard let service = proxy as? FanService else { return false }
            service.run(low: low, high: high, fixedRPM: fixedRPM, channel: endpoint) { [weak self] ok in self?.finish(ok) }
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
