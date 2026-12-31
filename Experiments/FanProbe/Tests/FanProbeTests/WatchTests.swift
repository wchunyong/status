@testable import FanLink
@testable import FanProbe
@testable import FanWatch
import XCTest

final class WatchTests: XCTestCase {
    func testWatchRequiresRealAcknowledgementAndStopsOnEOF() throws {
        let (peer, end) = try FanLink.pair()
        let finished = expectation(description: "watch stopped")
        DispatchQueue.global().async {
            XCTAssertTrue(watch(fd: end.fileDescriptor, timeout: 500))
            finished.fulfill()
        }
        try peer.pulse()
        try peer.pulse()
        peer.stop()
        wait(for: [finished], timeout: 1)
    }

    func testMissingOrInvalidReplyStopsControl() throws {
        let (peer, end) = try FanLink.pair()
        XCTAssertThrowsError(try peer.pulse(timeout: 20))
        try end.write(contentsOf: Data([0]))
        XCTAssertThrowsError(try peer.pulse(timeout: 20))
    }

    func testStallExpiresOnlyAfterFirstHeartbeat() throws {
        let (peer, end) = try FanLink.pair()
        XCTAssertTrue(watch(fd: end.fileDescriptor, timeout: 10))
        try peer.renew()
        XCTAssertFalse(watch(fd: end.fileDescriptor, timeout: 20))
    }

    func testTerminationCancelsSessionAndRejectsAnotherStart() throws {
        let gate = SessionGate()
        let (peer, end) = try FanLink.pair()
        let link = try FanLink(channel: end)
        XCTAssertTrue(gate.begin(link))
        XCTAssertFalse(gate.stop())
        XCTAssertThrowsError(try link.expectRenewal(timeout: 20))
        XCTAssertThrowsError(try peer.receiveSample())
        XCTAssertFalse(gate.begin(link))
        XCTAssertTrue(gate.end())
    }
}

extension WatchTests {
    func testStaleIdleTimeoutCannotEndAnotherSession() throws {
        let gate = SessionGate()
        let (link, _) = try FanLink.pair()
        let stale = gate.generation
        XCTAssertTrue(gate.begin(link))
        XCTAssertFalse(gate.expire(gate.generation))
        XCTAssertFalse(gate.end())
        XCTAssertFalse(gate.expire(stale))
        XCTAssertTrue(gate.expire(gate.generation))
        XCTAssertFalse(gate.begin(link))
    }
}

extension WatchTests {
    func testClosedClientDoesNotTriggerTimeoutBeforeArming() throws {
        let (peer, end) = try FanLink.pair()
        peer.stop()
        XCTAssertTrue(watch(fd: end.fileDescriptor, timeout: 50))
    }

    func testWatchIdentityCannotBeSubstitutedForService() throws {
        let rule = try FanIdentity.requirement(for: FanIdentity.watch, team: "ABCDEFGHIJ")
        XCTAssertTrue(rule.contains(FanIdentity.watch))
        XCTAssertFalse(rule.contains(FanIdentity.helper))
        XCTAssertThrowsError(try protectedHelper(at: "/Applications/FanProbe", name: "FanWatch"))
        XCTAssertThrowsError(try protectedHelper(at: "/Applications/Other", name: "Other"))
    }
}
