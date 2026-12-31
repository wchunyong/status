import AppKit
@testable import Status
import StatusCore
import SwiftUI
import XCTest

final class DisplayTests: XCTestCase {
    func testMovesAcrossFanAndKeepsLastVisibleItem() throws {
        var settings = StatusSettings()
        settings.move(.fan, by: -1, includingFan: true)
        settings.move(.memory, by: 1, includingFan: true)
        XCTAssertEqual(settings.menuOrder(includingFan: true), [.network, .fan, .memory, .cpu])
        for item in settings.menuOrder(includingFan: false) {
            settings.setVisible(false, item: item, includingFan: true)
        }
        settings.setVisible(false, item: .fan, includingFan: true)
        let data = try JSONEncoder().encode(settings)
        let restored = try JSONDecoder().decode(StatusSettings.self, from: data)
        XCTAssertEqual(restored.visibleItems(includingFan: true), [.fan])
        XCTAssertEqual(restored.visibleItems, [.network])
        let bar = StatusBarItemContent(sample: nil, settings: restored, fan: .unavailable)
        XCTAssertEqual(bar.columns.map(\.bottom), ["— RPM"])
    }

    @MainActor
    func testSettingsDoesNotLoadHostingTreeAndReleasesOnClose() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = NSApplication.shared
        let model = SettingsModel(store: SettingsStore(defaults: defaults))
        let owner = SettingsWindowController(settingsModel: model)
        var closed = false
        owner.onClose = { closed = true }
        let window = try XCTUnwrap(app.windows.first { $0.delegate === owner })
        XCTAssertTrue(window.contentView is SettingsView)
        window.close()
        XCTAssertTrue(closed)
        XCTAssertNil(window.contentViewController)
        XCTAssertNil(window.delegate)
    }

    func testFanPlacementRespectsOrderBeforeFiltering() throws {
        let json = #"{"itemOrder":["network","cpu","memory"],"hiddenItems":["network"],"fanPosition":2}"#
        let settings = try JSONDecoder().decode(StatusSettings.self, from: Data(json.utf8))
        let restored = try JSONDecoder().decode(StatusSettings.self, from: JSONEncoder().encode(settings))
        let bar = StatusBarItemContent(sample: nil, settings: restored, fan: FanReading(mean: 51, rpm: 1402))
        XCTAssertEqual(bar.columns.map(\.bottom), ["CPU", "1402 RPM", "MEM"])
        let ordinary = StatusBarItemContent(sample: nil, settings: restored)
        XCTAssertEqual(ordinary.columns.map(\.bottom), ["CPU", "MEM"])
    }

    func testFanVisibilityIndependentOfOtherMetrics() throws {
        let json = #"{"fanHidden":true}"#
        let settings = try JSONDecoder().decode(StatusSettings.self, from: Data(json.utf8))
        let bar = StatusBarItemContent(sample: nil, settings: settings, fan: .unavailable)
        XCTAssertEqual(bar.columns.count, 3)
    }

    @MainActor
    func testMenuRowsStayInsideTheirBounds() throws {
        var settings = StatusSettings()
        settings.hiddenItems = [.network, .memory]
        for compact in [false, true] {
            settings.compactMode = compact
            let image = StatusBarItemContent(sample: nil, settings: settings).image()
            let rep = try XCTUnwrap(image.representations.first as? NSBitmapImageRep)
            let rows = (0 ..< rep.pixelsHigh).filter { row in
                (0 ..< rep.pixelsWide).contains { (rep.colorAt(x: $0, y: row)?.alphaComponent ?? 0) > 0 }
            }
            XCTAssertTrue(rows.contains { $0 < 18 })
            XCTAssertTrue(rows.contains { $0 > 22 })
            XCTAssertFalse(rows.contains(0))
            XCTAssertFalse(rows.contains(39))
        }
    }

    @MainActor
    func testMemoryFormatChangesMenuBarWidth() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsModel(store: SettingsStore(defaults: defaults))
        settings.value.hiddenItems = [.network, .cpu]
        let monitor = MonitorModel()
        var frames: [StatusBarItemContent] = []
        let renderer = StatusBarRenderer(monitor: monitor, settings: settings) { frames.append($0) }
        defer { withExtendedLifetime(renderer) {} }
        func width() -> CGFloat {
            frames.last?.image().size.width ?? 0
        }
        let totalWidth = width()
        XCTAssertLessThanOrEqual(totalWidth, 52)
        let image = try XCTUnwrap(frames.last).image()
        XCTAssertTrue(image.isTemplate)
        let bitmap = try XCTUnwrap(image.representations.first as? NSBitmapImageRep)
        XCTAssertEqual(bitmap.pixelsWide, Int(totalWidth) * 2)
        XCTAssertEqual(bitmap.pixelsHigh, 40)
        XCTAssertTrue((0 ..< bitmap.pixelsHigh).contains { row in
            (0 ..< bitmap.pixelsWide).contains { (bitmap.colorAt(x: $0, y: row)?.alphaComponent ?? 0) > 0 }
        })
        settings.value.memoryFormat = .percent
        XCTAssertLessThan(width(), totalWidth)
        let percentWidth = width()
        settings.value.memoryFormat = .usedOnly
        XCTAssertGreaterThan(width(), percentWidth)
        XCTAssertLessThan(width(), totalWidth)
        settings.value.memoryFormat = .usedOfTotal
        settings.value.memoryUnit = .mb
        XCTAssertGreaterThan(width(), totalWidth)
        let megabyteWidth = width()
        settings.value.compactMode = true
        XCTAssertLessThan(width(), megabyteWidth)
        settings.value.memoryUnit = .autoGB
        XCTAssertLessThan(width(), totalWidth)
        let count = frames.count
        settings.value.showCPUPerCore.toggle()
        monitor.sample = Sample(cpuFraction: 0.5, memory: .zero,
                                networkRate: NetworkRate(bytesPerSecondIn: 10, bytesPerSecondOut: 0))
        XCTAssertEqual(frames.count, count, "不可见读数变化不应重绘")
    }
}

extension DisplayTests {
    @MainActor
    func testCoreGridUsesBoundedHeightAndFollowsToggle() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsModel(store: SettingsStore(defaults: defaults))
        let monitor = MonitorModel()
        let power = PowerControllerViewModel(settings: settings)
        let memory = MemoryStats(pageSize: 4096, freePages: 1_048_576, activePages: 0, inactivePages: 0,
                                 wiredPages: 524_288, compressedPages: 262_144, internalPages: 2_359_296,
                                 totalBytes: 17_179_869_184)
        func panelHeight(_ count: Int) throws -> CGFloat {
            let cores = (0 ..< count).map { Double($0 % 11) / 10 }
            monitor.sample = Sample(cpuFraction: 0.42, coreFractions: cores, memory: memory,
                                    networkRate: NetworkRate(bytesPerSecondIn: 1_572_864, bytesPerSecondOut: 8192))
            let panel = DetailPanelView(monitor: monitor, settings: settings, powerController: power,
                                        onOpenSettings: {}, onQuit: {})
            let view = NSHostingView(rootView: panel)
            let size = view.fittingSize
            if settings.value.showCPUPerCore, count == 12 {
                try capture(view, name: "CoreGrid")
                let content = StatusBarItemContent(sample: monitor.sample, settings: settings.value)
                let image = content.image()
                let preview = NSImageView(frame: NSRect(origin: .zero, size: image.size))
                preview.image = image
                try capture(preview, name: "MenuBar")
                var display = settings.value
                display.memoryFormat = .percent
                display.itemOrder = [.network, .cpu, .memory]
                let bar = StatusBarItemContent(sample: monitor.sample, settings: display,
                                               fan: FanReading(mean: 52.3, rpm: 1001))
                let live = Image(nsImage: bar.image()).renderingMode(.template)
                    .foregroundStyle(.white).padding(8).background(Color(white: 0.13))
                try capture(NSHostingView(rootView: live), name: "FanMenu")
                try capture(SettingsView(model: settings), name: "Settings")
                try capture(SettingsView(model: settings, page: .display), name: "Display")
            }
            return size.height
        }

        let collapsed = try panelHeight(12)
        settings.value.showCPUPerCore = true
        let expanded = try panelHeight(12)
        XCTAssertGreaterThan(expanded, collapsed)
        XCTAssertLessThanOrEqual(try panelHeight(64) - collapsed, 90)
        settings.value.showCPUPerCore = false
        XCTAssertEqual(try panelHeight(12), collapsed)
    }

    @MainActor
    private func capture(_ view: NSView, name: String) throws {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        if let dir = ProcessInfo.processInfo.environment["STATUS_SNAPSHOT_DIR"] {
            try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

#if FAN_LAB
    import FanLink
    import ServiceManagement

    extension DisplayTests {
        @MainActor
        func testUnconfirmedHandbackIsVisible() {
            let state = FanLabModel()
            state.finished(FanSample(mode: 1, rpm: 1520, target: 1520, mean: 55, peak: 58), confirmed: false)
            XCTAssertFalse(state.canStart)
            XCTAssertTrue(state.message.contains("未确认"))
            state.finished(FanSample(mode: 0, rpm: 1550, target: 1520, mean: 55, peak: 58), confirmed: false)
            XCTAssertTrue(state.message.contains("自动"))
            XCTAssertFalse(state.canStart)
            state.finished(nil, confirmed: true)
            XCTAssertTrue(state.message.contains("未确认"))
        }

        @MainActor
        func testDevelopmentBundleCannotRegisterPrivilegedService() {
            let state = FanLabModel()
            XCTAssertFalse(state.installed)
        }

        @MainActor
        func testApprovalIsNotReportedAsRegistrationFailure() throws {
            let state = FanLabModel()
            state.syncService(.requiresApproval)
            XCTAssertTrue(state.pending)
            XCTAssertFalse(state.enabled)
            XCTAssertTrue(state.notice.contains("批准"))
            XCTAssertEqual(state.serviceAction, "移除服务")
            let view = FanLabView(model: state)
            try capture(view, name: "FanApproval")
            XCTAssertTrue(state.pending)
            state.syncService(.notRegistered)
            XCTAssertFalse(state.pending)
            XCTAssertEqual(state.serviceAction, "启用服务")
        }

        @MainActor
        func testFanTabDefaultsAndSize() throws {
            let state = FanLabModel()
            XCTAssertFalse(state.running)
            XCTAssertEqual(state.draft.low, 49)
            XCTAssertEqual(state.draft.high, 90)
            XCTAssertFalse(state.canStart)
            state.apply(FanSample(mode: 1, rpm: 1420, target: 1410, mean: 55.32, peak: 58))
            XCTAssertFalse(state.canStart)
            state.apply(FanSample(mode: 0, rpm: 1001, target: 1000, mean: 54.25, peak: 57))
            XCTAssertTrue(state.canStart)
            let view = FanLabView(model: state)
            try capture(view, name: "FanLab")
            for mode in [FanMode.temperature, .fixed] {
                state.draft.mode = mode
                try capture(FanLabView(model: state), name: mode.rawValue)
            }
            state.apply(nil)
            XCTAssertFalse(state.canStart)
        }
    }
#endif

extension DisplayTests {
    @MainActor
    func testSettingsChannelDeliversOnlyWhileConnected() async throws {
        let (parent, endpoint) = try SettingsChannel.pair()
        let child = try SettingsChannel(endpoint)
        var messages = 0
        var closed = false
        child.listen { message in
            if case .front = message { messages += 1 }
        } disconnected: { closed = true }
        XCTAssertTrue(parent.send(.front))
        XCTAssertTrue(parent.send(.front))
        parent.close()
        for _ in 0 ..< 50 where !closed {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(messages, 2)
        XCTAssertTrue(closed)
        XCTAssertFalse(child.send(.front))
    }
}
