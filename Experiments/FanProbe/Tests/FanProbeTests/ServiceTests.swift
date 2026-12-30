@testable import FanLink
@testable import FanProbe
import XCTest
import XPC

final class ServiceTests: XCTestCase {
    func testServiceRestartsOnlyRecoverAValidMarker() throws {
        let path = NSTemporaryDirectory() + UUID().uuidString
        defer { unlink(path) }
        var attempts = 0
        try SessionLock.withNew(path: path) { try SessionLock.arm($0, id: UUID()) }
        try SessionLock.recover(path: path, id: nil) { attempts += 1 }
        try SessionLock.recover(path: path, id: nil) { attempts += 1 }
        XCTAssertEqual(attempts, 1)
        try SessionLock.withNew(path: path) { fd in
            XCTAssertEqual(write(fd, "bad", 3), 3)
        }
        XCTAssertThrowsError(try SessionLock.recover(path: path, id: nil) { attempts += 1 }) { error in
            XCTAssertTrue(error is SessionLock.InvalidMarker)
        }
        XCTAssertThrowsError(try SessionLock.withNew(path: path) { _ in XCTFail("Unsafe start") })
        XCTAssertEqual(attempts, 1)
    }

    func testServiceRejectsOverlappingWorkers() throws {
        let (link, _) = try FanLink.pair()
        let gate = SessionGate()
        XCTAssertTrue(gate.begin(link))
        XCTAssertFalse(gate.begin(link))
        XCTAssertFalse(gate.end())
        XCTAssertTrue(gate.begin(link))
        XCTAssertFalse(gate.end())
    }

    func testUnsignedClientsFailClosed() {
        XCTAssertThrowsError(try FanIdentity.requirement(for: FanIdentity.app, team: nil))
        XCTAssertThrowsError(try FanIdentity.requirement(for: FanIdentity.app, team: "bad"))
        let value = try? FanIdentity.requirement(for: FanIdentity.app, team: "ABCDEFGHIJ")
        XCTAssertTrue(value?.contains("ABCDEFGHIJ") == true)
        XCTAssertTrue(value?.contains(FanIdentity.app) == true)
    }
}

extension ServiceTests {
    func testNeverSpawnFromWritableBuildDirectory() {
        XCTAssertThrowsError(try watchExecutable(at: CommandLine.arguments[0]))
        XCTAssertThrowsError(try watchExecutable(at: "/tmp/FanProbe"))
        XCTAssertThrowsError(try watchExecutable(at: "/Applications/../tmp/FanProbe"))
    }
}

extension ServiceTests {
    func testInstallPathDoesNotRewriteExistingPrivateDirectories() {
        XCTAssertTrue(isCanonicalPath("/private/var/run"))
        XCTAssertFalse(isCanonicalPath("/private/var/../tmp"))
        XCTAssertFalse(isCanonicalPath("/Applications//FanProbe"))
    }
}

extension ServiceTests {
    func testServiceUsesKernelExecutablePathEvenWithRelativeBundleProgram() throws {
        let path = try serviceExecutablePath()
        XCTAssertTrue(isCanonicalPath(path))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: path))
        XCTAssertThrowsError(try watchExecutable(at: "Contents/MacOS/FanProbe"))
    }
}

extension ServiceTests {
    func testFanRequestRequiresValidNumbersAndAttachedSocket() throws {
        let (client, endpoint) = try FanLink.pair()
        let request = FanRequest.message(low: 49, high: 90, fixedRPM: 1750, channel: endpoint)
        XCTAssertFalse(FanIdentity.accepts(request, requirement: "identifier \"local.fake\""))
        XCTAssertFalse(FanIdentity.accepts(request, requirement: ""))
        let decoded = try XCTUnwrap(FanRequest(request))
        XCTAssertEqual(decoded.fixedRPM, 1750)
        try client.renew()
        try decoded.link.expectRenewal()
        XCTAssertNil(FanRequest(xpc_dictionary_create_empty()))
        xpc_dictionary_set_int64(request, "rpm", Int64.max)
        XCTAssertNil(FanRequest(request))
        xpc_dictionary_set_int64(request, "rpm", 0)
        xpc_dictionary_set_string(request, "low", "49")
        XCTAssertNil(FanRequest(request))
    }
}
