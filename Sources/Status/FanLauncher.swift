#if FAN_LAB
    import FanLink
    import Foundation
    import os

    /// One XPC request per session. The worker gets a private socket, never a filesystem path.
    final class FanLauncher: Sendable {
        private let client: FanLink
        private let endpoint: FileHandle
        private let result = OSAllocatedUnfairLock<Bool?>(initialState: nil)
        private let done = DispatchSemaphore(value: 0)

        init() throws {
            (client, endpoint) = try FanLink.pair()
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
        func run(low: Int, high: Int, update: @Sendable (FanSnapshot) -> Void) -> Bool {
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
            service.run(low: low, high: high, channel: endpoint) { [weak self] ok in self?.finish(ok) }
            while let sample = try? client.receiveSample(), (try? client.renew()) != nil {
                update(sample)
            }
            stop()
            guard done.wait(timeout: .now() + 7) == .success else { return false }
            return result.withLock { $0 == true }
        }
    }
#endif
