import Foundation
import IOKit.pwr_mgt

/// B1：断言归当前进程所有。显式关闭和析构均可安全重复执行。
public final class PowerController: @unchecked Sendable {
    private let lock = NSLock()
    private var assertion: IOPMAssertionID?
    private let acquire: @Sendable () -> IOPMAssertionID?
    private let release: @Sendable (IOPMAssertionID) -> Bool

    public convenience init() {
        self.init(acquire: {
            var identifier: IOPMAssertionID = 0
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Status: Keep Display Awake" as CFString, &identifier
            )
            return result == kIOReturnSuccess ? identifier : nil
        }, release: { IOPMAssertionRelease($0) == kIOReturnSuccess })
    }

    init(acquire: @escaping @Sendable () -> IOPMAssertionID?, release: @escaping @Sendable (IOPMAssertionID) -> Bool) {
        self.acquire = acquire
        self.release = release
    }

    public var isEnabled: Bool {
        lock.withLock { assertion != nil }
    }

    public func setEnabled(_ enabled: Bool) {
        lock.withLock { update(enabled) }
    }

    public func toggle() {
        lock.withLock { update(assertion == nil) }
    }

    private func update(_ enabled: Bool) {
        if enabled {
            if assertion == nil { assertion = acquire() }
        } else if let assertion, release(assertion) {
            self.assertion = nil
        }
    }

    deinit {
        if let assertion { _ = release(assertion) }
    }
}
