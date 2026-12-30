#if FAN_LAB
    import AppKit
    import FanLink
    @testable import Status
    import StatusCore
    import XCTest

    final class FanDailyTests: XCTestCase {
        @MainActor
        func testSliderCommitsOnceAndIgnoresDisabledOrInterruptedDrag() throws {
            let frame = NSRect(x: 0, y: 0, width: 288, height: 30)
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            let slider = SpeedSlider(frame: frame)
            window.contentView?.addSubview(slider)
            slider.minValue = 1350
            slider.maxValue = 2500
            slider.integerValue = 1750
            var sent: [Int] = []
            slider.commit = { sent.append($0) }
            func event(_ type: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 15), modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber,
                                                 context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            try slider.mouseDown(with: event(.leftMouseDown, 103))
            XCTAssertTrue(slider.dragging)
            for i in 0 ..< 500 {
                try slider.mouseDragged(with: event(.leftMouseDragged, 103 + CGFloat(i) * 0.12))
            }
            XCTAssertTrue(sent.isEmpty)
            XCTAssertEqual(slider.snapped, 2000)
            try slider.mouseUp(with: event(.leftMouseUp, 162))
            XCTAssertEqual(sent, [2000])
            XCTAssertFalse(slider.dragging)
            try slider.mouseDown(with: event(.leftMouseDown, 162))
            try slider.mouseDragged(with: event(.leftMouseDragged, 400))
            XCTAssertEqual(slider.snapped, 2500)
            slider.isEnabled = false
            try slider.mouseUp(with: event(.leftMouseUp, 400))
            try slider.mouseDown(with: event(.leftMouseDown, 50))
            XCTAssertFalse(slider.dragging)
            XCTAssertEqual(sent, [2000])
        }

        @MainActor
        func testOffDisablesModeAndSpeedAndHidesTemperatureEditor() throws {
            let model = FanLabModel()
            weak var released: FanLabView?
            try autoreleasepool {
                let view = FanLabView(model: model)
                released = view
                let mode = try XCTUnwrap(view.subviews.compactMap { $0 as? NSSegmentedControl }.first)
                XCTAssertFalse(mode.isEnabled)
                let slider = try XCTUnwrap(view.subviews.compactMap { $0 as? NSSlider }.first)
                XCTAssertTrue(slider.isHidden)
                XCTAssertFalse(slider.isEnabled)
                XCTAssertFalse(view.subviews.compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains("起调温度") })
            }
            XCTAssertNil(released)
        }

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
            XCTAssertEqual(model.draft, FanPlan())
            XCTAssertFalse(model.controlOn)
            model.setControl(false)
            XCTAssertFalse(model.running)
            XCTAssertEqual(model.selected.mode, .system)
            XCTAssertEqual(model.preferredMode, .temperature)
            if FanIdentity.sessionSeconds == nil {
                FanPlan(mode: .fixed, rpm: 1750).save(defaults)
                let active = FanLabModel(defaults: defaults)
                active.setControl(false)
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
                XCTAssertEqual(state.selected, FanPlan(mode: .temperature, low: 49, high: 90, rpm: 1850))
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

#if FAN_LAB
    extension FanDailyTests {
        @MainActor
        func testWindowSnapshotAndCommandsCannotEnableControlByEditing() throws {
            let model = FanLabModel()
            model.apply(FanSample(mode: 0, rpm: 1000, target: 1000, mean: 52, peak: 54))
            let original = model.draft
            model.perform(.mode(.fixed))
            model.perform(.speed(2250))
            XCTAssertEqual(model.draft, original)
            let state = FanPanelState(model)
            let data = try JSONEncoder().encode(SettingsMessage.update(state))
            guard case let .update(copy) = try JSONDecoder().decode(SettingsMessage.self, from: data) else {
                return XCTFail("Missing state")
            }
            XCTAssertEqual(state, copy)
            XCTAssertFalse(copy.canEdit)
            XCTAssertFalse(copy.controlOn)
            XCTAssertEqual(copy.reading.speed, "1000 RPM")
        }
    }
#endif
