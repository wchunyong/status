import Darwin
import Foundation

struct Reading {
    let mode: UInt8
    let rpm: Float
    let target: Float
    let minimum: Float
    let maximum: Float
    let temperatures: [Float]
    let suggested: Float

    init(_ smc: SMC) throws {
        guard try smc.byte("FNum") == 1 else { throw ProbeError("Expected a single fan") }
        mode = try smc.byte("F0Md")
        rpm = try smc.float("F0Ac")
        target = try smc.float("F0Tg")
        minimum = try smc.float("F0Mn")
        maximum = try smc.float("F0Mx")
        let keys = ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e", "Te05", "Te0S", "Te09", "Te0H"]
        temperatures = try keys.map(smc.float)
        guard let suggestion = Curve.target(sensors: temperatures, minimum: minimum, maximum: maximum) else {
            throw ProbeError("Invalid temperature or fan limits")
        }
        suggested = suggestion
    }

    func log() {
        let mean = temperatures.reduce(0, +) / Float(temperatures.count)
        let now = Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1e9
        print(String(format: "%.3f,%d,%.0f,%.0f,%.2f,%.2f,%.0f",
                     now, mode, rpm, target, mean, temperatures.max() ?? 0, suggested))
    }
}

extension SMC: FanIO {
    func read() throws -> Observation {
        let value = try Reading(self)
        value.log()
        guard value.minimum == 1000, value.maximum == 4900, let peak = value.temperatures.max() else {
            throw ProbeError("Unexpected limits")
        }
        return Observation(mode: value.mode, rpm: value.rpm, target: value.target, peak: peak, curve: value.suggested)
    }
}

private func recoverSession(_ smc: SMC, _ args: [String]) throws {
    guard geteuid() == 0, args.count == 2, let id = UUID(uuidString: args[1]) else {
        throw ProbeError("Invalid recovery")
    }
    try SessionLock.recover(id: id) {
        _ = try smc.byte("F0Md")
        try smc.releaseFan()
        print("Launcher verified automatic mode")
    }
}

func run() throws {
    let smc = try SMC()
    let args = Array(CommandLine.arguments.dropFirst())
    let recovery = args.first == "--recover"
    let session = recovery || args.first == "--guard" || args.first == "--worker"
    if !session { print("seconds,mode,actual,target,meanC,peakC,curve") }
    if session || args == ["--pulse"] || args == ["--curve"] || args == ["--sequence"] {
        var model = [CChar](repeating: 0, count: 64)
        var length = model.count
        guard sysctlbyname("hw.model", &model, &length, nil, 0) == 0,
              String(bytes: model.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, encoding: .utf8) == "Mac16,10",
              recovery || ProcessInfo.processInfo.thermalState == .nominal else { throw ProbeError("Host check failed") }
        if recovery { return try recoverSession(smc, args) }
        if session { return try runSession(smc, arguments: args) }
        // 避免短促的终端断开中断自动交还。每段最长取样 15 秒，外层控制器仍负责兜底。
        for code in [SIGINT, SIGHUP, SIGTERM, SIGPIPE] {
            signal(code, SIG_IGN)
        }
        let trial = Trial(fan: smc) { usleep(500_000) }
        if args != ["--curve"] {
            print("Start 2000 RPM, uid=\(geteuid())")
            _ = try trial.run(useCurve: false)
            print("Verified fixed response and handback")
        }
        if args == ["--sequence"] {
            for _ in 0 ..< 10 {
                usleep(500_000)
                let current = try smc.read()
                guard current.mode == 0 else { throw ProbeError("Mode changed") }
                if (980 ... 1050).contains(current.rpm), current.target <= 1050 { break }
            }
        }
        if args != ["--pulse"] {
            print("Start bounded temperature curve")
            _ = try trial.run(useCurve: true)
            print("Verified final curve setpoint and handback")
        }
        return
    }
    let count = args.isEmpty ? 1 : Int(args[0]) ?? 0
    guard (1 ... 600).contains(count), args.count <= 1 else { throw ProbeError("Usage: FanProbe [1...600]") }
    for index in 0 ..< count {
        if index > 0 { usleep(500_000) }
        try Reading(smc).log()
    }
}

do {
    try run()
} catch {
    FileHandle.standardError.write(Data("ERROR: \(error)\n".utf8))
    exit(1)
}
