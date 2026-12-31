import FanLink
@testable import FanProbe
@testable import FanWatch
import XCTest

final class RecoveryTests: XCTestCase {
    func testRecoveryRequiresMatchingArmedSession() throws {
        let path = NSTemporaryDirectory() + UUID().uuidString
        defer { unlink(path) }
        let id = UUID()
        var attempts = 0
        try SessionLock.recover(path: path, id: id) { attempts += 1 }
        XCTAssertEqual(attempts, 0)
        try SessionLock.withNew(path: path) { fd in
            try SessionLock.arm(fd, id: id)
            XCTAssertThrowsError(try SessionLock.withNew(path: path) { _ in XCTFail("Unexpected concurrent session") })
        }
        XCTAssertThrowsError(try SessionLock.withNew(path: path) { _ in XCTFail("Unexpected concurrent session") })
        XCTAssertThrowsError(try SessionLock.recover(path: path, id: UUID()) { attempts += 1 })
        XCTAssertEqual(attempts, 0)
        XCTAssertThrowsError(try SessionLock.recover(path: path, id: id) { throw ProbeError("busy") })
        try SessionLock.recover(path: path, id: id) { attempts += 1 }
        try SessionLock.recover(path: path, id: id) { attempts += 1 }
        XCTAssertEqual(attempts, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testNoRecoveryAfterConfirmedRelease() throws {
        let path = NSTemporaryDirectory() + UUID().uuidString
        defer { unlink(path) }
        let id = UUID()
        try SessionLock.withNew(path: path) { fd in
            try SessionLock.arm(fd, id: id)
            try SessionLock.clear(fd)
        }
        try SessionLock.recover(path: path, id: id) { XCTFail("Already restored") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testAcceleratedDayOfSamplingAndSessionChurn() throws {
        let gate = SessionGate()
        let queue = DispatchQueue(label: "watch-test")
        var samples = 0
        for _ in 0 ..< 1440 {
            let (client, endpoint) = try FanLink.pair()
            let worker = try FanLink(channel: endpoint)
            let (monitor, receiver) = try FanLink.pair()
            XCTAssertTrue(gate.begin(worker))
            queue.async {
                XCTAssertTrue(watch(fd: receiver.fileDescriptor, timeout: 3000))
            }
            var curve = try SessionCurve(low: 49, high: 90)
            var rpm: Float = 1000
            for tick in 0 ..< 30 {
                let mean = Float(48 + tick % 20)
                try worker.sendSample(mean: mean, rpm: rpm, target: rpm)
                let sample = try client.receiveSample()
                guard sample.mean == mean, sample.rpm == rpm else { return XCTFail("Invalid snapshot") }
                try client.renew()
                try worker.expectRenewal()
                try monitor.pulse()
                rpm = try curve.update(mean: mean, peak: mean, at: Double(tick * 2)) ?? rpm
                guard (1350 ... 2500).contains(rpm) else { return XCTFail("Limit exceeded") }
                samples += 1
            }
            client.stop()
            monitor.stop()
            queue.sync {}
            XCTAssertFalse(gate.end())
        }
        XCTAssertEqual(samples, 43200)
    }
}

extension RecoveryTests {
    func testLauncherCannotRaceSurvivingWorker() throws {
        let path = NSTemporaryDirectory() + UUID().uuidString
        defer { unlink(path) }
        let id = UUID()
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["5"]
        defer {
            if child.isRunning {
                child.terminate()
                child.waitUntilExit()
            }
        }
        try SessionLock.withNew(path: path) { fd in
            try SessionLock.arm(fd, id: id)
            child.standardInput = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
            try child.run()
        }
        let other = open(path, O_RDWR | O_EXLOCK | O_NONBLOCK)
        if other >= 0 { close(other) }
        XCTAssertLessThan(other, 0)
        child.terminate()
        child.waitUntilExit()
        var restored = false
        try SessionLock.recover(path: path, id: id) { restored = true }
        XCTAssertTrue(restored)
    }
}
