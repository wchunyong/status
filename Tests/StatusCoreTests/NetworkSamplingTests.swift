import Darwin
@testable import StatusCore
import XCTest

final class NetworkSamplingTests: XCTestCase {
    private func counts(_ bytes: UInt64) -> NetworkCounters {
        NetworkCounters(bytesIn: bytes, bytesOut: bytes * 2)
    }

    func testFailureRequiresNewBaseline() {
        var tracker = NetworkRateTracker()
        _ = tracker.update([1: counts(1_000_000_000)], interval: 1)
        XCTAssertEqual(tracker.update(nil, interval: 1).bytesPerSecondIn, 0)
        XCTAssertEqual(tracker.update([1: counts(1_000_002_000)], interval: 1).bytesPerSecondIn, 0)
        XCTAssertEqual(tracker.update([1: counts(1_000_002_100)], interval: 1).bytesPerSecondOut, 200)
    }

    func testInterfacesJoinResetLeaveAndReappearIndependently() {
        var tracker = NetworkRateTracker()
        _ = tracker.update([1: counts(100)], interval: 1)
        XCTAssertEqual(tracker.update([1: counts(120), 2: counts(9000)], interval: 2).bytesPerSecondIn, 10)
        XCTAssertEqual(tracker.update([1: counts(160), 2: counts(9010)], interval: 1).bytesPerSecondIn, 50)
        XCTAssertEqual(tracker.update([1: counts(170), 2: counts(0)], interval: 1).bytesPerSecondIn, 10)
        XCTAssertEqual(tracker.update([1: counts(200)], interval: 1).bytesPerSecondIn, 30)
        XCTAssertEqual(tracker.update([2: counts(9999)], interval: 1).bytesPerSecondIn, 0)
        XCTAssertEqual(tracker.update([:], interval: 1).bytesPerSecondIn, 0)
        XCTAssertEqual(tracker.update([1: counts(1000)], interval: 1).bytesPerSecondIn, 0)
    }

    func testAbnormalIntervalRebasesWithoutDroppingNextValidDelta() {
        var tracker = NetworkRateTracker()
        _ = tracker.update([1: counts(0)], interval: 1)
        XCTAssertEqual(tracker.update([1: counts(5000)], interval: 11).bytesPerSecondIn, 0)
        XCTAssertEqual(tracker.update([1: counts(5010)], interval: 1).bytesPerSecondIn, 10)
    }

    func testInterfaceSelectionExcludesTunnelsBridgesAndInactiveInterfaces() {
        for name in ["en0", "en12"] {
            XCTAssertTrue(NetworkSnapshotReader.includes(name: name, flags: IFF_UP))
        }
        for name in ["bridge0", "utun4", "awdl0", "lo0", "en", "enX"] {
            XCTAssertFalse(NetworkSnapshotReader.includes(name: name, flags: IFF_UP))
        }
        XCTAssertFalse(NetworkSnapshotReader.includes(name: "en0", flags: 0))
        XCTAssertFalse(NetworkSnapshotReader.includes(name: "en0", flags: IFF_UP | IFF_LOOPBACK))
    }
}

extension NetworkSamplingTests {
    func testParses64BitCountersAndRejectsTruncatedMessages() {
        var header = if_msghdr2()
        header.ifm_msglen = UInt16(MemoryLayout<if_msghdr2>.size + 12)
        header.ifm_type = UInt8(RTM_IFINFO2)
        header.ifm_addrs = RTA_IFP
        header.ifm_flags = IFF_UP
        header.ifm_index = 7
        header.ifm_data.ifi_ibytes = 5_000_000_000
        header.ifm_data.ifi_obytes = 10_000_000_000
        let prefix = withUnsafeBytes(of: header) { Array($0) }
        let address: [UInt8] = [12, UInt8(AF_LINK), 7, 0, 6, 3, 0, 0] + Array("en0".utf8) + [0]
        let message = prefix + address
        XCTAssertEqual(message.withUnsafeBytes(NetworkSnapshotReader.parse), [7: counts(5_000_000_000)])
        for length in 1 ..< message.count {
            XCTAssertNil(message.prefix(length).withUnsafeBytes(NetworkSnapshotReader.parse))
        }
        var invalid = message
        invalid[prefix.count + 5] = 99
        XCTAssertNil(invalid.withUnsafeBytes(NetworkSnapshotReader.parse))
    }
}
