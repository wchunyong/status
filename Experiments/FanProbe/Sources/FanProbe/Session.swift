import Darwin
import FanLink

/// Include time spent in SMC I/O and acknowledgements in the final wait.
struct SessionDeadline {
    let start: Double

    func waitMilliseconds(at now: Double) -> Int32 {
        let elapsed = now - start
        let remaining = Double(FanIdentity.sessionSeconds) - elapsed
        guard elapsed.isFinite, elapsed >= 0, remaining > 0 else { return 0 }
        return Int32(min(2, remaining) * 1000)
    }
}

struct SessionCurve {
    let low: Float
    let high: Float
    private var hot = false
    private var prior: (time: Double, mean: Float)?
    private var lastWrite: (time: Double, rpm: Float)?

    init(low: Int, high: Int) throws {
        guard (40 ... 55).contains(low), (75 ... 90).contains(high) else { throw ProbeError("Invalid thresholds") }
        self.low = Float(low)
        self.high = Float(high)
    }

    mutating func update(mean: Float, peak: Float, at time: Double) throws -> Float? {
        guard time.isFinite, (5 ... 78).contains(mean), (5 ... 78).contains(peak) else { throw ProbeError("Bad sample") }
        var filtered = mean
        if let prior {
            let dt = time - prior.time
            guard dt > 0, dt < 5 else { throw ProbeError("Stale sample") }
            let tau: Double = mean > prior.mean ? 2 : 10
            filtered = prior.mean + (mean - prior.mean) * Float(1 - exp(-dt / tau))
        }
        prior = (time, filtered)
        // Preserve the upper curve. Taper the midrange reduction to zero at 2300 RPM.
        let linear = 1000 + 3900 * (filtered - low) / (high - low)
        let reduction = min(180, max(0, (2300 - linear) * 0.6))
        hot = peak >= (hot ? 67 : 70)
        let rpm: Float = hot ? 2500 : min(2500, max(1350, (linear - reduction).rounded()))
        if let lastWrite, time - lastWrite.time < 4 || abs(rpm - lastWrite.rpm) < 100 { return nil }
        lastWrite = (time, rpm)
        return rpm
    }
}

/// 温度传感器损坏也必须能交还。此处只依赖模式键。
func recover(mode: () throws -> UInt8, reset: () throws -> Void, pause: () -> Void) throws {
    // Only armed sessions reach this path. Even an initial zero can predate the manual write.
    for _ in 0 ..< 3 {
        try? reset()
        for sample in 1 ... 3 {
            pause()
            guard (try? mode()) == 0 else { break }
            if sample == 3 { return }
        }
    }
    throw ProbeError("Automatic mode NOT confirmed")
}

struct ResponseTracker {
    private var requested: Float?
    private var misses = 0

    mutating func command(_ target: Float) {
        requested = target
    }

    mutating func check(mode: UInt8, rpm: Float, target: Float, peak: Float) throws {
        guard (5 ... 78).contains(peak), (801 ... 3000).contains(rpm) else { throw ProbeError("Unsafe reading") }
        guard let requested else {
            guard mode == 0, (900 ... 1150).contains(rpm), (999 ... 1150).contains(target), peak <= 75
            else { throw ProbeError("Fan already controlled or busy") }
            return
        }
        guard mode == 1, abs(target - requested) <= 5 else { throw ProbeError("Unexpected owner or target") }
        misses = abs(rpm - requested) <= 120 ? 0 : misses + 1
        guard misses < 3 else { throw ProbeError("Fan did not track") }
    }
}

func confirmWrite(target: Float, read: () throws -> (UInt8, Float), pause: () -> Void) throws {
    // F0Md and F0Tg may update at different times. Only retry reads, never the target write.
    for attempt in 0 ... 4 {
        if attempt > 0 { pause() }
        let (mode, rpm) = try read()
        if mode == 1, abs(rpm - target) <= 5 { return }
    }
    throw ProbeError("Write not confirmed")
}
