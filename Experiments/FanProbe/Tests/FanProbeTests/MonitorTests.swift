import FanLink
@testable import FanProbe
import XCTest

final class MonitorTests: XCTestCase {
    func testKillAndHangOnlyRecoverAfterArm() throws {
        for (script, expected) in [("exit 1", 0), ("printf '\\001'; kill -9 $$", 1),
                                   ("printf '\\001'; exec /bin/sleep 4", 1)]
        {
            var attempts = 0
            let child = Process()
            child.executableURL = URL(fileURLWithPath: "/bin/sh")
            child.arguments = ["-c", script]
            XCTAssertThrowsError(try supervise(child, timeout: 500) { attempts += 1 })
            XCTAssertFalse(child.isRunning)
            XCTAssertEqual(attempts, expected)
        }
    }

    func testConfirmedReleaseDoesNotResetNewOwner() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", "printf '\\001\\002\\003'"]
        try supervise(child, timeout: 1000) { XCTFail("Unexpected recovery") }
    }

    func testUnsafeOrUnresponsiveHardware() throws {
        var tracker = ResponseTracker()
        XCTAssertThrowsError(try tracker.check(mode: 1, rpm: 1000, target: 1000, peak: 65))
        try tracker.check(mode: 0, rpm: 1000, target: 1000, peak: 65)
        tracker.command(2000)
        XCTAssertThrowsError(try tracker.check(mode: 1, rpm: 1900, target: 1800, peak: 65))
        XCTAssertThrowsError(try tracker.check(mode: 1, rpm: 2000, target: 2000, peak: 80))
        try tracker.check(mode: 1, rpm: 1000, target: 2000, peak: 65)
        try tracker.check(mode: 1, rpm: 1000, target: 2000, peak: 65)
        XCTAssertThrowsError(try tracker.check(mode: 1, rpm: 1000, target: 2000, peak: 65))
    }
}

extension MonitorTests {
    func testClientLossEndsSession() throws {
        let id = UUID()
        let listener = try FanLink(listen: id)
        let worker = try FanLink(connect: id)
        let client = try listener.acceptClient(uid: getuid())
        try worker.sendSample(mean: 53.25, rpm: 1748, target: 1750)
        let sample = try client.receiveSample()
        XCTAssertEqual(sample.mean, 53.25)
        XCTAssertEqual(sample.rpm, 1748)
        XCTAssertEqual(sample.target, 1750)
        try client.renew()
        try worker.expectRenewal()
        client.stop()
        XCTAssertThrowsError(try worker.expectRenewal())
    }
}

extension MonitorTests {
    func testSocketUnlinkedBeforeClientCanCrash() throws {
        let id = UUID()
        let server = try FanLink(listen: id)
        let peer = try FanLink(connect: id)
        let client = try server.acceptClient(uid: getuid())
        XCTAssertFalse(FileManager.default.fileExists(atPath: "/private/tmp/status-fan-" + id.uuidString))
        try client.renew()
        try peer.expectRenewal()
    }
}
