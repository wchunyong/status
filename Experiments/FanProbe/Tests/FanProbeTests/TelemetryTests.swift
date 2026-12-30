@testable import FanLink
@testable import FanProbe
import XCTest

private final class SensorStub: FanSensors {
    var keys: [String] = []
    var bad = false
    var count: UInt8 = 1

    func byte(_ key: String) throws -> UInt8 {
        keys.append(key)
        return key == "FNum" ? count : 0
    }

    func float(_ key: String) throws -> Float {
        keys.append(key)
        switch key {
        case "F0Mx": return 4900
        case "F0Mn", "F0Ac", "F0Tg": return 1000
        case "Tp01": return bad ? .nan : 72
        default: return 60
        }
    }
}

final class TelemetryTests: XCTestCase {
    func testReadStaticLimitsOnceAndAllDynamicKeysEveryTick() throws {
        let smc = SensorStub()
        let reader = try FanReader(smc)
        let sample = try reader.sample()
        XCTAssertEqual(sample.mean, 61)
        XCTAssertEqual(sample.peak, 72)
        XCTAssertTrue(sample.canStart)
        XCTAssertEqual(smc.keys.count, 18)
        smc.keys.removeAll()
        _ = try reader.sample()
        XCTAssertEqual(smc.keys.count, 15)
        XCTAssertEqual(Set(smc.keys).count, 15)
        XCTAssertTrue(["F0Ac", "F0Md", "F0Tg"].allSatisfy(smc.keys.contains))
        smc.bad = true
        XCTAssertThrowsError(try reader.sample())
        smc.count = 2
        XCTAssertThrowsError(try FanReader(smc))
    }

    func testAnonymousLinkRejectsFileAndHandlesDisconnect() throws {
        XCTAssertThrowsError(try FanLink(channel: FileHandle.nullDevice))
        let (peer, endpoint) = try FanLink.pair()
        let worker = try FanLink(channel: endpoint)
        try worker.sendSample(mean: 55, rpm: 1456, target: 1457)
        XCTAssertEqual(try peer.receiveSample().target, 1457)
        peer.stop()
        XCTAssertThrowsError(try worker.expectRenewal())
    }
}
