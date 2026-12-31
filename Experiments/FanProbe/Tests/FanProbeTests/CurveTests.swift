@testable import FanProbe
import XCTest

final class CurveTests: XCTestCase {
    func testPiecewiseCurve() {
        let inputs: [Float] = [40, 49, 60, 69.5, 90, 93]
        let values = inputs.map { Curve.target(sensors: [$0], minimum: 1000, maximum: 4900) }
        XCTAssertEqual(values, [1000, 1000, 2046, 2950, 4900, 4900])
        XCTAssertEqual(Curve.target(sensors: [55, 65], minimum: 1000, maximum: 4900), 2046)
    }

    func testRejectsInvalidTelemetry() {
        for values: [Float] in [[], [.nan], [40, .infinity], [0], [-1], [130]] {
            XCTAssertNil(Curve.target(sensors: values, minimum: 1000, maximum: 4900))
        }
        XCTAssertNil(Curve.target(sensors: [55], minimum: 4900, maximum: 1000))
    }

    func testTargetAloneIsNotSuccess() {
        XCTAssertFalse(Curve.verified(actual: 1000, target: 2000, requested: 2000))
        XCTAssertFalse(Curve.verified(actual: 2001, target: 1000, requested: 2000))
        XCTAssertTrue(Curve.verified(actual: 1995, target: 2000, requested: 2000))
    }
}
