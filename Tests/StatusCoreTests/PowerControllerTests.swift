import Darwin
import os
@testable import StatusCore
import XCTest

/// 测试电源控制功能（屏幕常亮）
final class PowerControllerTests: XCTestCase {
    func testPowerControllerInitialStateIsDisabled() {
        let controller = PowerController()
        XCTAssertFalse(controller.isEnabled)
    }

    func testDisplayAssertionOwnedByCurrentProcess() throws {
        let controller = PowerController()
        controller.setEnabled(true)
        defer { controller.setEnabled(false) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g", "assertions"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let lines = try XCTUnwrap(String(data: output, encoding: .utf8)).split(separator: "\n")
        XCTAssertTrue(lines.contains { $0.contains("pid \(getpid())(") && $0.contains("PreventUserIdleDisplaySleep") })
    }

    func testPowerControllerToggle() {
        let controller = PowerController()

        XCTAssertFalse(controller.isEnabled)

        controller.toggle()
        XCTAssertTrue(controller.isEnabled)

        controller.toggle()
        XCTAssertFalse(controller.isEnabled)
    }

    func testPowerControllerSetEnabled() {
        let controller = PowerController()

        controller.setEnabled(true)
        XCTAssertTrue(controller.isEnabled)

        controller.setEnabled(false)
        XCTAssertFalse(controller.isEnabled)
    }

    func testReleasesExactlyOnceOnDisableOrDeinit() {
        let releases = OSAllocatedUnfairLock(initialState: [UInt32]())
        var controller: PowerController? = PowerController(acquire: { 42 }, release: { identifier in
            releases.withLock { $0.append(identifier) }
            return true
        })
        controller?.setEnabled(true)
        controller?.setEnabled(true)
        controller?.setEnabled(false)
        controller?.setEnabled(false)
        XCTAssertEqual(releases.withLock { $0 }, [42])
        controller?.setEnabled(true)
        controller = nil
        XCTAssertEqual(releases.withLock { $0 }, [42, 42])
    }

    func testFailedAssertionDoesNotReportEnabled() {
        let controller = PowerController(acquire: { nil }, release: { _ in XCTFail("No assertion to release"); return false })
        controller.setEnabled(true)
        XCTAssertFalse(controller.isEnabled)
    }
}
