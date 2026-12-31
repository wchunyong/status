import Foundation

public protocol FanSensors: AnyObject {
    func byte(_ key: String) throws -> UInt8
    func float(_ key: String) throws -> Float
}

public struct FanSample: Sendable {
    public let mode: UInt8
    public let rpm: Float
    public let target: Float
    public let mean: Float
    public let peak: Float

    public init(mode: UInt8, rpm: Float, target: Float, mean: Float, peak: Float) {
        self.mode = mode
        self.rpm = rpm
        self.target = target
        self.mean = mean
        self.peak = peak
    }

    public var canStart: Bool {
        mode == 0 && (900 ... 1150).contains(rpm) && (999 ... 1150).contains(target) && (5 ... 75).contains(peak)
    }
}

/// Each connection owns its limits. Never reuse a reader after sleep or an I/O failure.
public struct FanReader {
    private static let sensors = ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e", "Te05", "Te0S", "Te09", "Te0H"]
    private let smc: any FanSensors

    public init(_ smc: any FanSensors) throws {
        guard try smc.byte("FNum") == 1, try smc.float("F0Mn") == 1000, try smc.float("F0Mx") == 4900
        else { throw ProbeError("Unsupported fan limits") }
        self.smc = smc
    }

    public func sample() throws -> FanSample {
        var sum: Float = 0
        var peak: Float = 0
        for key in Self.sensors {
            let value = try smc.float(key)
            guard (5 ... 120).contains(value) else { throw ProbeError("Invalid sensor") }
            sum += value
            peak = max(peak, value)
        }
        return try FanSample(mode: smc.byte("F0Md"), rpm: smc.float("F0Ac"), target: smc.float("F0Tg"),
                             mean: sum / Float(Self.sensors.count), peak: peak)
    }
}
