import Darwin
import FanLink
@testable import FanProbe
import XCTest

final class EnduranceTests: XCTestCase {
    func testQuieterMidrangeKeepsHotTargetsAndMonotonicity() throws {
        var previous: Float = 1350
        for degree in 40 ... 78 {
            var curve = try SessionCurve(low: 49, high: 90)
            let temp = Float(degree)
            let target = try XCTUnwrap(curve.update(mean: temp, peak: temp, at: 0))
            XCTAssertGreaterThanOrEqual(target, previous)
            XCTAssertLessThanOrEqual(target, 2500)
            if degree == 58 { XCTAssertLessThanOrEqual(target, 1700) }
            if degree >= 63 { XCTAssertGreaterThanOrEqual(target, 2332) }
            previous = target
        }
    }

    func testHotspotHysteresisAndStaleData() throws {
        var curve = try SessionCurve(low: 49, high: 90)
        XCTAssertEqual(try curve.update(mean: 52, peak: 58, at: 0), 1350)
        XCTAssertNil(try curve.update(mean: 54, peak: 71, at: 2))
        XCTAssertEqual(try curve.update(mean: 54, peak: 69, at: 4), 2500)
        XCTAssertNil(try curve.update(mean: 54, peak: 67, at: 8))
        XCTAssertEqual(try curve.update(mean: 54, peak: 66, at: 10), 1350)
        XCTAssertThrowsError(try curve.update(mean: 54, peak: .nan, at: 11))
        XCTAssertThrowsError(try curve.update(mean: 54, peak: 79, at: 12))
        XCTAssertThrowsError(try curve.update(mean: 54, peak: 68, at: 15))
    }

    func testWatchReapedEvenWhenSuspended() throws {
        let (peer, end) = try FanLink.pair()
        defer { peer.stop() }
        for path in ["/usr/bin/true", "/bin/sleep"] {
            let pid = try WatchChild.spawn(path: path, input: end.fileDescriptor)
            if path == "/bin/sleep" { XCTAssertEqual(kill(pid, SIGSTOP), 0) }
            WatchChild.reap(pid)
            XCTAssertEqual(waitpid(pid, nil, WNOHANG), -1)
            XCTAssertEqual(errno, ECHILD)
        }
        XCTAssertThrowsError(try WatchChild.spawn(path: "/missing/FanWatch", input: end.fileDescriptor))
    }
}
