import FanLink

struct Observation {
    let mode: UInt8
    let rpm: Float
    let target: Float
    let peak: Float
    let curve: Float
}

protocol FanIO {
    func read() throws -> Observation
    func setManual(_ enabled: Bool) throws
    func setTarget(_ rpm: Float) throws
}

struct Trial {
    let fan: FanIO
    let wait: () -> Void

    func run(useCurve: Bool) throws -> Bool {
        let base = try fan.read()
        guard base.mode == 0, (900 ... 1150).contains(base.rpm), (999 ... 1150).contains(base.target),
              (5 ... 75).contains(base.peak) else { throw ProbeError("Unsafe baseline or existing controller") }
        do {
            try fan.setManual(true)
            try sample(useCurve: useCurve, initial: base)
        } catch {
            try handBack()
            throw error
        }
        try handBack()
        return true
    }

    private func handBack() throws {
        if let current = try? fan.read(), current.mode == 0 { return }
        for _ in 0 ..< 3 {
            try? fan.setManual(false)
            wait()
            if let current = try? fan.read(), current.mode == 0 { return }
        }
        throw ProbeError("Automatic mode not confirmed. Restore fan management immediately.")
    }

    private func sample(useCurve: Bool, initial: Observation) throws {
        var reading = initial
        var requested: Float = 0
        var confirmations = 0
        for index in 0 ..< (useCurve ? 30 : 12) {
            let next = useCurve ? min(2500, max(1350, reading.curve)) : 2000
            if index == 0 || (index % 6 == 0 && abs(next - requested) >= 100) {
                try fan.setTarget(next)
                requested = next
                confirmations = 0
            }
            wait()
            reading = try fan.read()
            guard reading.mode == 1, (5 ... 78).contains(reading.peak), reading.rpm > 800,
                  abs(reading.target - requested) <= 5 else { throw ProbeError("Telemetry or controller mismatch") }
            let tracks = Curve.verified(actual: reading.rpm, target: reading.target, requested: requested)
            confirmations = tracks ? confirmations + 1 : 0
        }
        guard confirmations >= 2 else { throw ProbeError("No sustained physical response") }
    }
}
