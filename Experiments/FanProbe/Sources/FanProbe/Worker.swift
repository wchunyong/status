import Darwin
import FanLink
import Foundation

private func clockSeconds() -> Double {
    Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1e9
}

func runWorker(id: UUID, link: FanLink, low: Int, high: Int, fixedRPM: Int = 0) throws {
    let curve = try SessionCurve(low: low, high: high, fixedRPM: fixedRPM)
    let smc = try SMC()
    let reader = try FanReader(smc)
    try withWatch { watch in
        try SessionLock.withNew { lock in
            var worker = Worker(id: id, smc: smc, reader: reader, link: link, watch: watch, lock: lock, curve: curve)
            do {
                try worker.run()
            } catch {
                try worker.finish()
                throw error
            }
            try worker.finish()
        }
    }
}

private struct Worker {
    let id: UUID
    let smc: SMC
    let reader: FanReader
    let link: FanLink
    let watch: FanLink
    let lock: Int32
    var curve: SessionCurve
    var tracker = ResponseTracker()
    var armed = false

    mutating func run() throws {
        let deadline = SessionDeadline(start: clockSeconds())
        while deadline.waitMilliseconds(at: clockSeconds()) > 0 {
            let sample = try reader.sample()
            guard ProcessInfo.processInfo.thermalState == .nominal else { throw ProbeError("Thermal state changed") }
            try tracker.check(mode: sample.mode, rpm: sample.rpm, target: sample.target, peak: sample.peak)
            let mean = sample.mean
            try link.sendSample(mean: mean, rpm: sample.rpm, target: sample.target)
            if let rpm = try link.clientRenewal() { try curve.adjustFixedRPM(rpm) }
            try watch.pulse()
            let now = clockSeconds()
            guard deadline.waitMilliseconds(at: now) > 0 else { return }
            let next = try curve.update(mean: mean, peak: sample.peak, at: now)
            if !armed {
                guard try smc.byte("F0Md") == 0 else { throw ProbeError("New owner") }
                try SessionLock.arm(lock, id: id)
                armed = true
                try smc.setManual(true)
            }
            if let next {
                try smc.setTarget(next)
                tracker.command(next)
                try confirmWrite(target: next, read: {
                    try (smc.byte("F0Md"), smc.float("F0Tg"))
                }, pause: { usleep(125_000) })
            }
            let delay = deadline.waitMilliseconds(at: clockSeconds())
            guard delay > 0 else { return }
            do {
                try link.waitForNextTick(milliseconds: delay)
            } catch is FanLink.Failure {
                return
            }
        }
    }

    func finish() throws {
        guard armed else { return }
        try smc.releaseFan()
        try SessionLock.clear(lock)
    }
}
