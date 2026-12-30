import FanLink
@testable import FanProbe
import XCTest

final class MonitorTests: XCTestCase {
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
        let (client, endpoint) = try FanLink.pair()
        let worker = try FanLink(channel: endpoint)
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
    func testAnonymousEndpointHasNoFilesystemAddress() throws {
        let (client, endpoint) = try FanLink.pair()
        let peer = try FanLink(channel: endpoint)
        var address = sockaddr_un()
        var length = socklen_t(MemoryLayout<sockaddr_un>.size)
        let result = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(endpoint.fileDescriptor, $0, &length) }
        }
        XCTAssertEqual(result, 0)
        XCTAssertEqual(address.sun_path.0, 0)
        try client.renew()
        try peer.expectRenewal()
    }
}
