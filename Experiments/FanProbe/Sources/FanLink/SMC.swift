import Foundation
import IOKit

public struct ProbeError: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) {
        self.description = description
    }
}

/// 仅供 Mac16,10 的独立验证工具使用。SMC 结构复用自已移除的 Fan.swift。
public final class SMC: FanSensors {
    private let connection: io_connect_t
    private var metadata: [String: SMCKeyInfoData] = [:]

    public init() throws {
        var model = [CChar](repeating: 0, count: 64)
        var length = model.count
        guard sysctlbyname("hw.model", &model, &length, nil, 0) == 0,
              String(bytes: model.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, encoding: .utf8) == "Mac16,10"
        else { throw ProbeError("Unsupported model") }
        guard MemoryLayout<SMCParamStruct>.stride == 80,
              MemoryLayout<SMCParamStruct>.offset(of: \.bytes) == 48
        else {
            throw ProbeError("Unexpected AppleSMC ABI")
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { throw ProbeError("AppleSMC missing") }
        defer { IOObjectRelease(service) }
        var handle: io_connect_t = 0
        let result = IOServiceOpen(service, mach_task_self_, 0, &handle)
        guard result == 0 else { throw ProbeError("AppleSMC open failed: \(result)") }
        connection = handle
    }

    deinit {
        IOServiceClose(connection)
    }

    private func call(_ key: String, _ command: UInt8, data: [UInt8] = []) throws -> SMCParamStruct {
        var input = SMCParamStruct()
        input.key = key.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
        input.data8 = command
        if command != 9 {
            guard let info = metadata[key] else { throw ProbeError("No metadata: \(key)") }
            input.keyInfo = info
            if command == 6 {
                guard data.count == info.dataSize else { throw ProbeError("Bad length") }
                withUnsafeMutableBytes(of: &input.bytes) { $0.copyBytes(from: data) }
            }
        }
        let size = MemoryLayout<SMCParamStruct>.stride
        var length = size
        var output = SMCParamStruct()
        let result = IOConnectCallStructMethod(connection, 2, &input, size, &output, &length)
        guard result == 0, output.result == 0, length == size else {
            let codes = String(format: "IOKit=0x%08x SMC=0x%02x", result, output.result)
            throw ProbeError("\(key) command=\(command) \(codes)")
        }
        return output
    }

    private func read(_ key: String, type: String, size: UInt32) throws -> SMCBytes {
        if metadata[key] == nil {
            let info = try call(key, 9).keyInfo
            guard info.dataSize == size, info.dataType == type.utf8.reduce(0, { ($0 << 8) | UInt32($1) }) else {
                throw ProbeError("Unexpected key format: \(key)")
            }
            metadata[key] = info
        }
        return try call(key, 5).bytes
    }

    #if FAN_HELPER
        public func setManual(_ enabled: Bool) throws {
            _ = try call("F0Md", 6, data: [enabled ? 1 : 0])
        }

        public func setTarget(_ rpm: Float) throws {
            guard (1350 ... 2500).contains(rpm) else { throw ProbeError("Target out of trial range") }
            _ = try call("F0Tg", 6, data: withUnsafeBytes(of: rpm) { Array($0) })
        }

    #endif

    public func byte(_ key: String) throws -> UInt8 {
        try read(key, type: "ui8 ", size: 1).b0
    }

    public func float(_ key: String) throws -> Float {
        let bytes = try read(key, type: "flt ", size: 4)
        let value = withUnsafeBytes(of: bytes) { $0.loadUnaligned(as: Float.self) }
        guard value.isFinite else { throw ProbeError("Non-finite value: \(key)") }
        return value
    }
}

private struct SMCVersion {
    var major: UInt8 = 0
    var minor: UInt8 = 0
    var build: UInt8 = 0
    var reserved: UInt8 = 0
    var release: UInt16 = 0
}

private struct SMCPLimitData {
    var version: UInt16 = 0
    var length: UInt16 = 0
    var cpuPLimit: UInt32 = 0
    var gpuPLimit: UInt32 = 0
    var memPLimit: UInt32 = 0
}

private struct SMCKeyInfoData {
    var dataSize: UInt32 = 0
    var dataType: UInt32 = 0
    var dataAttributes: UInt8 = 0
    // Keep the Swift layout aligned with the AppleSMC C ABI. Without these
    // bytes the enclosing SMCParamStruct is 76 bytes instead of 80, and reads
    // can succeed at the IOKit level while returning empty key data.
    var reserved0: UInt8 = 0
    var reserved1: UInt8 = 0
    var reserved2: UInt8 = 0
}

private struct SMCBytes {
    var b0: UInt8 = 0
    var b1: UInt8 = 0
    var b2: UInt8 = 0
    var b3: UInt8 = 0
    var b4: UInt8 = 0
    var b5: UInt8 = 0
    var b6: UInt8 = 0
    var b7: UInt8 = 0
    var b8: UInt8 = 0
    var b9: UInt8 = 0
    var b10: UInt8 = 0
    var b11: UInt8 = 0
    var b12: UInt8 = 0
    var b13: UInt8 = 0
    var b14: UInt8 = 0
    var b15: UInt8 = 0
    var b16: UInt8 = 0
    var b17: UInt8 = 0
    var b18: UInt8 = 0
    var b19: UInt8 = 0
    var b20: UInt8 = 0
    var b21: UInt8 = 0
    var b22: UInt8 = 0
    var b23: UInt8 = 0
    var b24: UInt8 = 0
    var b25: UInt8 = 0
    var b26: UInt8 = 0
    var b27: UInt8 = 0
    var b28: UInt8 = 0
    var b29: UInt8 = 0
    var b30: UInt8 = 0
    var b31: UInt8 = 0
}

private struct SMCParamStruct {
    var key: UInt32 = 0
    var vers = SMCVersion()
    var pLimitData = SMCPLimitData()
    var keyInfo = SMCKeyInfoData()
    var result: UInt8 = 0
    var status: UInt8 = 0
    var data8: UInt8 = 0
    var data32: UInt32 = 0
    var bytes = SMCBytes()
}
