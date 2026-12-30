import FanLink
@testable import FanProbe
import XCTest

final class DailyTests: XCTestCase {
    func testLongRunDoesNotRequireRestartOrRedundantWrites() throws {
        var curve = try SessionCurve(low: 49, high: 90, fixedRPM: 1800)
        var writes = 0
        let deadline = SessionDeadline(start: 0)
        for i in 0 ... 43200 {
            let now = Double(i * 2)
            #if FAN_LOCAL_STATUS
                XCTAssertEqual(deadline.waitMilliseconds(at: now), 2000)
            #else
                if now >= 180 { XCTAssertEqual(deadline.waitMilliseconds(at: now), 0) }
            #endif
            if let rpm = try curve.update(mean: Float(49 + i % 15), peak: 66, at: now) {
                writes += 1
                XCTAssertEqual(rpm, 1800)
            }
        }
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(deadline.waitMilliseconds(at: .nan), 0)
        XCTAssertEqual(deadline.waitMilliseconds(at: -1), 0)
    }

    func testFixedSpeedCannotBypassHeatOrSensorProtection() throws {
        for rpm in [-1, 1, 1349, 2501, Int.max] {
            XCTAssertThrowsError(try SessionCurve(low: 49, high: 90, fixedRPM: rpm))
        }
        for rpm in [1350, 1800, 2450] {
            var curve = try SessionCurve(low: 49, high: 90, fixedRPM: rpm)
            XCTAssertEqual(try curve.update(mean: 55, peak: 60, at: 0), Float(rpm))
            XCTAssertEqual(try curve.update(mean: 60, peak: 70, at: 4), 2500)
            XCTAssertNil(try curve.update(mean: 60, peak: 68, at: 6))
            XCTAssertEqual(try curve.update(mean: 60, peak: 66, at: 8), Float(rpm))
            XCTAssertThrowsError(try curve.update(mean: 60, peak: 79, at: 10))
            XCTAssertThrowsError(try curve.update(mean: 60, peak: 65, at: 15))
        }
    }
}
