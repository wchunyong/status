import FanLink
@testable import FanProbe
import XCTest

final class DeadlineTests: XCTestCase {
    func testValidationIsIsolatedFromStandardLab() {
        #if FAN_LOCAL_STATUS
            XCTAssertEqual(FanIdentity.app, "com.wchunyong.status")
            XCTAssertNil(FanIdentity.sessionSeconds)
        #elseif FAN_QUALIFICATION
            XCTAssertEqual(FanIdentity.app, "com.wchunyong.status.fanlab.trial6")
            XCTAssertEqual(FanIdentity.sessionSeconds, 180)
        #else
            XCTAssertEqual(FanIdentity.app, "com.wchunyong.status.fanlab")
            XCTAssertEqual(FanIdentity.sessionSeconds, 60)
        #endif
        XCTAssertEqual(FanIdentity.watch, FanIdentity.app + ".watch")
        XCTAssertEqual(FanIdentity.helper, FanIdentity.app + ".helper")
    }

    func testLastWaitNeverExtendsSessionAndInvalidTimesStop() {
        let deadline = SessionDeadline(start: 900)
        guard let seconds = FanIdentity.sessionSeconds else { return }
        let end = 900 + Double(seconds)
        XCTAssertEqual(deadline.waitMilliseconds(at: 900), 2000)
        XCTAssertEqual(deadline.waitMilliseconds(at: end - 0.125), 125)
        XCTAssertEqual(deadline.waitMilliseconds(at: end - 0.0002), 0)
        for time in [end, end + 1, 899, .nan, .infinity] {
            XCTAssertEqual(deadline.waitMilliseconds(at: time), 0)
        }
    }

    func testLoadAndCooldownTraceRespectsSessionLimit() throws {
        // Mac16,10 under its original controller, 72 s CPU load, then cooldown.
        // Replay only temperatures. The resulting targets were never sent to SMC.
        let trace: [(Double, Float)] = [
            (0.003, 49.88), (2.025, 54.91), (4.043, 55.55), (6.065, 56.32), (8.086, 57.0),
            (10.107, 57.78), (12.128, 57.68), (14.148, 58.7), (16.17, 58.88), (18.192, 59.15),
            (20.213, 59.31), (22.235, 59.48), (24.257, 59.73), (26.278, 59.87), (28.297, 59.97),
            (30.32, 60.23), (32.342, 60.27), (34.363, 60.46), (36.386, 60.94), (38.408, 60.74),
            (40.43, 60.75), (42.453, 60.92), (44.475, 60.98), (46.497, 61.04), (48.518, 61.38),
            (50.538, 61.37), (52.56, 61.3), (54.581, 61.57), (56.603, 61.56), (58.625, 62.14),
            (60.646, 61.8), (62.668, 61.96), (64.688, 61.96), (66.709, 61.97), (68.73, 62.06),
            (70.753, 62.04), (73.468, 59.44), (75.511, 55.4), (77.559, 54.77), (79.598, 56.78),
            (81.641, 54.1), (83.685, 53.76), (85.718, 53.45), (87.76, 53.39), (89.809, 53.17),
            (91.84, 52.89), (93.882, 52.73), (95.93, 53.08), (97.968, 52.79), (100.018, 52.4),
            (102.053, 54.59), (104.093, 52.36), (106.132, 52.16), (108.18, 52.16), (110.227, 51.95),
            (112.279, 51.85), (114.327, 51.86),
        ]
        var curve = try SessionCurve(low: 49, high: 90)
        let deadline = SessionDeadline(start: 0)
        var targets: [Float] = []
        for (time, mean) in trace {
            guard deadline.waitMilliseconds(at: time) > 0 else { break }
            if let target = try curve.update(mean: mean, peak: mean, at: time) { targets.append(target) }
        }
        var expected: [Float] = [1350, 1458, 1612, 1739, 1859, 2006, 2119]
        #if FAN_QUALIFICATION || FAN_LOCAL_STATUS
            expected += [1941, 1754, 1597, 1478, 1350]
        #endif
        XCTAssertEqual(targets, expected)
    }
}
