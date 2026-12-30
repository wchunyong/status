import Foundation

/// 统一采集调度，持有各 Provider 的上一次基线，产出可显示的 `Sample`。
///
/// 设计为 `actor`（B8）：采样与基线状态串行化，跨线程安全。
/// 口径见 B2，睡眠/唤醒边界见 B4，单调时钟见 B5。
public actor SystemMonitor {
    private var prevCPUTicks: [CPUTicks]?
    private var networkTracker = NetworkRateTracker()
    private var prevMonotonic: Double?

    public init() {}

    /// 采集一次，返回显示快照。
    /// 首次调用只建立基线：CPU 返回 0，网络返回 0 速率（无前值可做差）。
    public func sample() -> Sample {
        let now = MonotonicClock.nowSeconds()

        let interval = now - (prevMonotonic ?? now)
        prevMonotonic = now

        let ticks = CPUSnapshotReader.read() ?? []
        let previous = DeltaDecision.shouldDiscard(intervalSeconds: interval) ? ticks : (prevCPUTicks ?? ticks)
        let usage = CPUUsage.usage(prev: previous, curr: ticks)
        prevCPUTicks = ticks

        let memory = MemorySnapshotReader.read() ?? .zero
        let rate = networkTracker.update(NetworkSnapshotReader.readInterfaces(), interval: interval)
        return Sample(cpuFraction: usage.total, coreFractions: usage.cores, memory: memory, networkRate: rate)
    }

    /// 睡眠唤醒后重置基线（B4）：丢弃下一次差值，避免速率尖峰。
    public func resetAfterWake() {
        prevCPUTicks = nil
        networkTracker = NetworkRateTracker()
        prevMonotonic = nil
    }
}
