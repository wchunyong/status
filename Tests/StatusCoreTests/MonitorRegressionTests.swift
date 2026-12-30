@testable import StatusCore
import XCTest

final class MonitorRegressionTests: XCTestCase {
    func testAutoFormatDoesNotLabelMegabytesAsGigabytes() {
        let memory = MemoryStats(pageSize: 1_048_576, freePages: 1536, activePages: 0,
                                 inactivePages: 0, wiredPages: 0, compressedPages: 0, totalBytes: 2_147_483_648)
        XCTAssertEqual(MemoryDisplayFormatter().string(for: memory), "512M/2G")
    }

    func testResetOfOneCPUCounterDiscardsThatCore() {
        let first = CPUTicks(user: 10, system: 10, nice: 0, idle: 30)
        let last = CPUTicks(user: 20, system: 15, nice: 0, idle: 25)
        XCTAssertEqual(CPUUsage.fraction(prev: [first], curr: [last]), 0)
    }

    func testSampleCarriesLogicalCoreFractions() async {
        let sample = await SystemMonitor().sample()
        XCTAssertEqual(sample.coreFractions.count, CPUSnapshotReader.read()?.count)
        XCTAssertTrue(sample.coreFractions.allSatisfy { $0 == 0 })
    }

    func testCoreOrderAndWeightedTotal() {
        let zero = CPUTicks(user: 0, system: 0, nice: 0, idle: 0)
        let current = [CPUTicks(user: 1, system: 1, nice: 1, idle: 1), zero,
                       CPUTicks(user: 0, system: 0, nice: 0, idle: 8)]
        let usage = CPUUsage.usage(prev: [zero, zero, zero], curr: current)
        XCTAssertEqual(usage.cores, [0.75, 0, 0])
        XCTAssertEqual(usage.total, 0.25)
        XCTAssertEqual(CPUUsage.usage(prev: [], curr: current).cores, [0, 0, 0])
    }
}
