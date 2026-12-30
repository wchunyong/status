import Darwin
import FanLink
import Foundation

private func notifyGuard(_ byte: UInt8) throws {
    var value = byte
    guard write(STDOUT_FILENO, &value, 1) == 1 else { throw ProbeError("Guard disconnected") }
}

private func clockSeconds() -> Double {
    Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1e9
}

func runWorker(_ smc: SMC, arguments: [String]) throws {
    guard geteuid() == 0, arguments.count == 4, let id = UUID(uuidString: arguments[1]),
          let low = Int(arguments[2]), let high = Int(arguments[3])
    else { throw ProbeError("Invalid session") }
    let curve = try SessionCurve(low: low, high: high)
    signal(SIGPIPE, SIG_IGN)
    let link = try FanLink(channel: .standardInput)
    try SessionLock.withNew { lock in
        var worker = Worker(smc: smc, link: link, id: id, lock: lock, curve: curve)
        do {
            try worker.run()
        } catch is FanLink.Failure {
            // Disconnect, sleep and a missed heartbeat all end the lease.
        } catch {
            try worker.finish()
            throw error
        }
        try worker.finish()
    }
}

private struct Worker {
    let smc: SMC
    let link: FanLink
    let id: UUID
    let lock: Int32
    var curve: SessionCurve
    var tracker = ResponseTracker()
    var armed = false

    mutating func run() throws {
        let reader = try FanReader(smc)
        let start = clockSeconds()
        while clockSeconds() - start < 60 {
            let sample = try reader.sample()
            guard ProcessInfo.processInfo.thermalState == .nominal else { throw ProbeError("Thermal state changed") }
            try tracker.check(mode: sample.mode, rpm: sample.rpm, target: sample.target, peak: sample.peak)
            let mean = sample.mean
            try link.sendSample(mean: mean, rpm: sample.rpm, target: sample.target)
            try link.expectRenewal()
            let now = clockSeconds()
            guard now - start < 60 else { return }
            let next = try curve.update(mean: mean, at: now)
            if !armed {
                guard try smc.byte("F0Md") == 0 else { throw ProbeError("New owner") }
                try notifyGuard(1)
                armed = true
                try SessionLock.arm(lock, id: id)
                try smc.setManual(true)
            } else {
                try notifyGuard(2)
            }
            if let next {
                try smc.setTarget(next)
                tracker.command(next)
                try confirmWrite(target: next, read: {
                    try (smc.byte("F0Md"), smc.float("F0Tg"))
                }, pause: { usleep(125_000) })
            }
            try link.waitForNextTick()
        }
    }

    func finish() throws {
        guard armed else { return }
        try smc.releaseFan()
        try SessionLock.clear(lock)
        try notifyGuard(3)
    }
}
