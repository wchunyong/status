import Foundation
#if canImport(Darwin)
    import Darwin
#endif

// MARK: - CPU

/// 读取实时 CPU 逐核 tick 快照（Mach host_processor_info）。资源安全见 B1。
public enum CPUSnapshotReader {
    public static func read() -> [CPUTicks]? {
        var numCPU: natural_t = 0
        var cpuLoad: UnsafeMutablePointer<integer_t>?
        var count: mach_msg_type_number_t = 0
        let host = mach_host_self()
        // B1：host_processor_info 的内核分配 + mach_host_self 的 send right 都必须配对释放，
        // 放在 guard 之前保证成功/失败两条路径都不泄漏。
        defer {
            if let p = cpuLoad {
                let size = vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.stride)
                vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: p)), size)
            }
            mach_port_deallocate(mach_task_self_, host)
        }
        let result = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &numCPU, &cpuLoad, &count)
        guard result == KERN_SUCCESS, let info = cpuLoad, numCPU > 0 else { return nil }

        var ticks: [CPUTicks] = []
        ticks.reserveCapacity(Int(numCPU))
        let stride = Int(CPU_STATE_MAX)
        for core in 0 ..< Int(numCPU) {
            let base = core * stride
            // tick 计数非负；防御性 clamp 到 >=0
            let user = UInt64(max(0, Int(info[base + Int(CPU_STATE_USER)])))
            let system = UInt64(max(0, Int(info[base + Int(CPU_STATE_SYSTEM)])))
            let nice = UInt64(max(0, Int(info[base + Int(CPU_STATE_NICE)])))
            let idle = UInt64(max(0, Int(info[base + Int(CPU_STATE_IDLE)])))
            ticks.append(CPUTicks(user: user, system: system, nice: nice, idle: idle))
        }
        return ticks
    }
}

// MARK: - Memory

/// 读取实时内存页统计（Mach host_statistics64）。totalBytes 取 sysctl hw.memsize。
public enum MemorySnapshotReader {
    public static func read() -> MemoryStats? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) } // B1：send right 配对释放
        let result = withUnsafeMutablePointer(to: &stats) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(host, HOST_VM_INFO64, rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return MemoryStats(
            pageSize: UInt64(getpagesize()),
            freePages: UInt64(stats.free_count),
            activePages: UInt64(stats.active_count),
            inactivePages: UInt64(stats.inactive_count),
            wiredPages: UInt64(stats.wire_count),
            compressedPages: UInt64(stats.compressor_page_count),
            purgeablePages: UInt64(stats.purgeable_count),
            internalPages: UInt64(stats.internal_page_count),
            totalBytes: ProcessInfo.processInfo.physicalMemory
        )
    }
}

// MARK: - Network

/// 读取实时网络累计字节（sysctl NET_RT_IFLIST2，原生 64 位计数器，无 4GB 回绕）。
public enum NetworkSnapshotReader {
    /// 保留原有累计值接口。速率采样必须用 readInterfaces() 区分失败和真实的零。
    public static func read() -> NetworkCounters {
        let zero = NetworkCounters(bytesIn: 0, bytesOut: 0)
        guard let interfaces = readInterfaces() else { return zero }
        return interfaces.values.reduce(zero) {
            NetworkCounters(bytesIn: $0.bytesIn &+ $1.bytesIn, bytesOut: $0.bytesOut &+ $1.bytesOut)
        }
    }

    /// nil 表示读取失败，空字典表示没有符合 D8 的接口。
    public static func readInterfaces() -> [UInt16: NetworkCounters]? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var needed = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &needed, nil, 0) == 0, needed > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: needed)
        return buffer.withUnsafeMutableBytes { raw in
            guard sysctl(&mib, UInt32(mib.count), raw.baseAddress, &needed, nil, 0) == 0,
                  needed > 0, needed <= raw.count else { return nil }
            return parse(UnsafeRawBufferPointer(rebasing: raw.prefix(needed)))
        }
    }

    static func includes(name: String, flags: Int32) -> Bool {
        flags & IFF_UP != 0 && flags & IFF_LOOPBACK == 0 && name.hasPrefix("en")
            && name.utf8.count > 2 && name.utf8.dropFirst(2).allSatisfy { (48 ... 57).contains($0) }
    }

    static func parse(_ buffer: UnsafeRawBufferPointer) -> [UInt16: NetworkCounters]? {
        var result: [UInt16: NetworkCounters] = [:]
        var offset = 0
        while offset < buffer.count {
            guard buffer.count - offset >= 4 else { return nil }
            let length = Int(buffer.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
            guard length >= 4, length <= buffer.count - offset else { return nil }
            defer { offset += length }
            guard buffer[offset + 3] == RTM_IFINFO2 else { continue }
            let headerSize = MemoryLayout<if_msghdr2>.size
            guard length >= headerSize else { return nil }
            let message = buffer.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
            guard message.ifm_addrs & RTA_IFP != 0 else { continue }
            // RTM_IFINFO2 的首个地址是可变长度 sockaddr_dl，不能假定存在完整的 sdl_data 数组。
            let start = offset + headerSize
            let end = offset + length
            guard let dataOffset = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_data),
                  let lengthOffset = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_nlen),
                  start + dataOffset <= end, buffer[start + 1] == AF_LINK else { return nil }
            let nameStart = start + dataOffset
            let nameEnd = nameStart + Int(buffer[start + lengthOffset])
            let addressEnd = start + Int(buffer[start])
            guard nameEnd <= addressEnd, addressEnd <= end else { return nil }
            guard let name = String(bytes: buffer[nameStart ..< nameEnd], encoding: .utf8) else { return nil }
            guard includes(name: name, flags: message.ifm_flags) else { continue }
            result[message.ifm_index] = NetworkCounters(bytesIn: message.ifm_data.ifi_ibytes,
                                                        bytesOut: message.ifm_data.ifi_obytes)
        }
        return result
    }
}
