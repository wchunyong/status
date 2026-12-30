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

func runSession(_ smc: SMC, arguments: [String]) throws {
    guard geteuid() == 0, arguments.count == 4, let id = UUID(uuidString: arguments[1]),
          let low = Int(arguments[2]), let high = Int(arguments[3])
    else { throw ProbeError("Invalid session") }
    let curve = try SessionCurve(low: low, high: high)
    signal(SIGPIPE, SIG_IGN)
    if arguments[0] == "--guard" {
        try runGuard(smc, arguments: arguments)
        return
    }
    try SessionLock.validateWorker()
    let link = try FanLink(connect: id)
    var worker = Worker(smc: smc, link: link, id: id, curve: curve)
    do {
        try worker.run()
    } catch is FanLink.Failure {
        // Socket closure, sleep or a missed renewal all end the session.
    } catch {
        try worker.finish()
        throw error
    }
    try worker.finish()
}

private struct Worker {
    let smc: SMC
    let link: FanLink
    let id: UUID
    var curve: SessionCurve
    var tracker = ResponseTracker()
    var armed = false

    mutating func run() throws {
        let start = clockSeconds()
        while clockSeconds() - start < 60 {
            let sample = try Reading(smc)
            guard let peak = sample.temperatures.max(), sample.minimum == 1000, sample.maximum == 4900,
                  ProcessInfo.processInfo.thermalState == .nominal else { throw ProbeError("Unsafe hardware") }
            try tracker.check(mode: sample.mode, rpm: sample.rpm, target: sample.target, peak: peak)
            let mean = sample.temperatures.reduce(0, +) / Float(sample.temperatures.count)
            try link.sendSample(mean: mean, rpm: sample.rpm, target: sample.target)
            try link.expectRenewal()
            let now = clockSeconds()
            guard now - start < 60 else { return }
            let next = try curve.update(mean: mean, at: now)
            if !armed {
                guard try smc.byte("F0Md") == 0 else { throw ProbeError("New owner") }
                try notifyGuard(1)
                armed = true
                try SessionLock.arm(STDIN_FILENO, id: id)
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
        try SessionLock.clear(STDIN_FILENO)
        try notifyGuard(3)
    }
}
