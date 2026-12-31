import FanLink
@testable import FanProbe
import XCTest

private final class FakeFan: FanIO {
    var manual = false
    var tracks = true
    var target: Float = 1000
    var peak: Float = 55
    var curve: Float = 1650
    var writes: [Float] = []
    var failAfterMode = false
    var refuseRestore = false

    func read() throws -> Observation {
        Observation(mode: manual ? 1 : 0, rpm: tracks ? target : 1000, target: target, peak: peak, curve: curve)
    }

    func setManual(_ enabled: Bool) throws {
        if !enabled, refuseRestore { return }
        manual = enabled
        if !enabled { target = 1000 }
    }

    func setTarget(_ rpm: Float) throws {
        if failAfterMode { throw ProbeError("denied") }
        writes.append(rpm)
        target = rpm
    }
}

final class TrialTests: XCTestCase {
    func testStepAndHandback() throws {
        let fan = FakeFan()
        XCTAssertTrue(try Trial(fan: fan, wait: {}).run(useCurve: false))
        XCTAssertFalse(fan.manual)
        XCTAssertEqual(fan.writes, [2000])
    }

    func testStopsOnFaultAndRequiresRealResponse() {
        let fan = FakeFan()
        fan.failAfterMode = true
        XCTAssertThrowsError(try Trial(fan: fan, wait: {}).run(useCurve: false))
        XCTAssertFalse(fan.manual)
        fan.failAfterMode = false
        fan.tracks = false
        XCTAssertThrowsError(try Trial(fan: fan, wait: {}).run(useCurve: false))
        XCTAssertFalse(fan.manual)
        fan.tracks = true
        fan.refuseRestore = true
        XCTAssertThrowsError(try Trial(fan: fan, wait: {}).run(useCurve: false))
    }

    func testDeclinesIfAlreadyManagedOrTooHot() {
        let fan = FakeFan()
        fan.manual = true
        XCTAssertThrowsError(try Trial(fan: fan, wait: {}).run(useCurve: false))
        XCTAssertTrue(fan.manual)
        fan.manual = false
        fan.peak = 85
        XCTAssertThrowsError(try Trial(fan: fan, wait: {}).run(useCurve: false))
        XCTAssertTrue(fan.writes.isEmpty)
    }

    func testCurveTracksCoolingAfterShortLoad() throws {
        let fan = FakeFan()
        var ticks = 0
        let trial = Trial(fan: fan) {
            ticks += 1
            if ticks == 4 { fan.curve = 3000 }
            if ticks == 10 { fan.curve = 2450 }
            if ticks == 17 { fan.curve = 1500 }
        }
        XCTAssertTrue(try trial.run(useCurve: true))
        XCTAssertEqual(fan.writes, [1650, 2500, 1500])
        XCTAssertFalse(fan.manual)
    }

    func testBoundedCurve() throws {
        let fan = FakeFan()
        let trial = Trial(fan: fan) { fan.curve = 1850 }
        XCTAssertTrue(try trial.run(useCurve: true))
        XCTAssertEqual(fan.writes, [1650, 1850])
        XCTAssertFalse(fan.manual)
    }
}
