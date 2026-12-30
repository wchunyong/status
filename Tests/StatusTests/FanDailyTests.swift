#if FAN_LAB
    import AppKit
    import FanLink
    @testable import Status
    import StatusCore
    import XCTest

    final class FanDailyTests: XCTestCase {
        @MainActor
        func testLiveMenuRoundsActualSpeedAndKeepsWidth() {
            var settings = StatusSettings()
            settings.itemOrder = [.network, .cpu, .memory]
            settings.memoryFormat = .percent
            for compact in [false, true] {
                settings.compactMode = compact
                let value = FanReading(mean: 52.3, rpm: 1001.4)
                let content = StatusBarItemContent(sample: nil, settings: settings, fan: value)
                XCTAssertEqual(content.columns.count, 4)
                XCTAssertEqual(content.columns.last?.top, "52°C")
                XCTAssertEqual(content.columns.last?.bottom, "1001 RPM")
                XCTAssertTrue(content.accessibilityText.contains("风扇"))
                let missing = StatusBarItemContent(sample: nil, settings: settings, fan: .unavailable)
                XCTAssertEqual(missing.imageSize.width, content.imageSize.width)
                XCTAssertEqual(missing.columns.last?.top, "—°C")
                let same = FanReading(mean: 52.2, rpm: 1001)
                XCTAssertEqual(content, StatusBarItemContent(sample: nil, settings: settings, fan: same))
                XCTAssertEqual(content.image().size.height, 20)
            }
        }

        @MainActor
        func testOffSwitchRemembersFixedSpeedWithoutRearming() throws {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = FanLabModel(defaults: defaults)
            XCTAssertFalse(model.controlOn)
            XCTAssertEqual(model.preferredMode, .temperature)
            model.edit { $0.mode = .fixed }
            model.edit { $0.rpm = 1750 }
            XCTAssertFalse(model.controlOn)
            model.setControl(false)
            XCTAssertFalse(model.running)
            XCTAssertEqual(model.selected.mode, .system)
            XCTAssertEqual(model.preferredMode, .fixed)
            if FanIdentity.sessionSeconds == nil {
                let reopened = FanLabModel(defaults: defaults)
                XCTAssertEqual(reopened.preferredMode, .fixed)
                XCTAssertEqual(reopened.draft.rpm, 1750)
                XCTAssertFalse(reopened.controlOn)
            }
        }

        func testUnresponsiveAppStopsRenewingWithOnlyOneQueuedUpdate() {
            let delivery = FanDelivery()
            XCTAssertEqual(delivery.next(), .deliver)
            XCTAssertEqual(delivery.next(), .skip)
            delivery.received()
            XCTAssertEqual(delivery.next(), .deliver)
            XCTAssertEqual(delivery.next(), .skip)
            XCTAssertEqual(delivery.next(), .skip)
            XCTAssertEqual(delivery.next(), .stop)
        }

        @MainActor
        func testInterruptionClearsSavedPlanAndKeepsActualReadings() throws {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let plan = FanPlan(mode: .temperature, low: 50, high: 83, rpm: 1850)
            plan.save(defaults)
            let state = FanLabModel(defaults: defaults)
            if FanIdentity.sessionSeconds == nil {
                XCTAssertEqual(state.selected, FanPlan(mode: .temperature, low: 50, high: 90, rpm: 1850))
                state.finished(FanSample(mode: 0, rpm: 1420, target: 1000, mean: 52, peak: 54), confirmed: false)
                XCTAssertEqual(state.reading.speed, "1420 RPM")
                XCTAssertEqual(FanPlan.load(defaults).mode, .system)
                XCTAssertTrue(state.notice.contains("中断"))
            } else {
                XCTAssertEqual(state.selected.mode, .system)
            }
            XCTAssertEqual(state.selected.mode, .system)
            XCTAssertFalse(state.running)
        }

        @MainActor
        func testExternalControlDisablesTakeoverAndClearsStaleReadings() {
            let state = FanLabModel()
            state.draft.mode = .fixed
            state.apply(FanSample(mode: 1, rpm: 1700, target: 1800, mean: 50, peak: 55))
            XCTAssertFalse(state.canApply)
            XCTAssertEqual(state.activeTitle, "其他工具控制")
            state.apply(nil)
            XCTAssertEqual(state.reading, .unavailable)
            XCTAssertFalse(state.canStart)
            state.apply(FanSample(mode: 0, rpm: 1000, target: 1000, mean: 50, peak: 55))
            XCTAssertEqual(state.activeTitle, "系统自动")
            XCTAssertTrue(state.canApply)
            XCTAssertTrue(state.canStart)
        }

        @MainActor
        func testPreferencesFailClosedAndRequireExplicitApply() throws {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = FanLabModel(defaults: defaults)
            XCTAssertEqual(model.draft.mode, .system)
            model.draft.mode = .fixed
            model.draft.rpm = 1750
            XCTAssertEqual(FanPlan.load(defaults).mode, .system)
            model.draft.save(defaults)
            XCTAssertEqual(FanPlan.load(defaults), model.draft)
            model.draft.rpm = 8000
            model.draft.save(defaults)
            XCTAssertEqual(FanPlan.load(defaults).mode, .system)
            model.finished(nil, confirmed: false)
            XCTAssertFalse(model.canStart)
            XCTAssertFalse(model.running)
        }
    }
#endif
