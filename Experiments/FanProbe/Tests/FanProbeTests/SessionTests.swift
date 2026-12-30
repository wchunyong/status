@testable import FanProbe
import XCTest

final class SessionTests: XCTestCase {
    func testCurveSuppressesJitterAndReactsFasterToHeat() throws {
        var curve = try SessionCurve(low: 49, high: 90)
        XCTAssertEqual(try curve.update(mean: 55, at: 0), 1571)
        XCTAssertNil(try curve.update(mean: 56, at: 2))
        let raised = try XCTUnwrap(curve.update(mean: 72, at: 4))
        XCTAssertEqual(raised, 2500)
        XCTAssertNil(try curve.update(mean: 50, at: 6))
        let lowered = try XCTUnwrap(curve.update(mean: 50, at: 8))
        XCTAssertLessThan(lowered, raised)
        XCTAssertGreaterThan(lowered, 1350)
    }

    func testBoundsInvalidAndSuspend() throws {
        XCTAssertThrowsError(try SessionCurve(low: 60, high: 65))
        XCTAssertThrowsError(try SessionCurve(low: 49, high: 100))
        var curve = try SessionCurve(low: 52, high: 85)
        XCTAssertEqual(try curve.update(mean: 45, at: 0), 1350)
        XCTAssertThrowsError(try curve.update(mean: .nan, at: 2))
        XCTAssertThrowsError(try curve.update(mean: 59, at: 9))
        XCTAssertThrowsError(try curve.update(mean: 59, at: -1))
    }

    func testGuardOnlyRecoversAnArmedSession() throws {
        var lease = GuardLease()
        XCTAssertFalse(lease.armed)
        XCTAssertThrowsError(try lease.accept(2))
        try lease.accept(1)
        XCTAssertTrue(lease.armed)
        try lease.accept(2)
        XCTAssertThrowsError(try lease.accept(4))
        XCTAssertTrue(lease.armed)
        try lease.accept(3)
        XCTAssertFalse(lease.armed)
    }

    func testRecoveryIgnoresThermometryAndRetries() throws {
        var attempts = 0
        try recover(mode: { attempts >= 2 ? 0 : 1 }, reset: {
            attempts += 1
            if attempts == 1 { throw ProbeError("busy") }
        }, pause: {})
        XCTAssertEqual(attempts, 2)
        XCTAssertThrowsError(try recover(mode: { 1 }, reset: {}, pause: {}))
        try recover(mode: { 0 }, reset: { XCTFail("Already automatic") }, pause: {})
    }
}
