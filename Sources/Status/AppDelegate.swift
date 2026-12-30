import AppKit
import Combine
import StatusCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = SettingsStore()
    private lazy var settingsModel = SettingsModel(store: store)
    private lazy var monitor = SystemMonitor()
    private let monitorModel = MonitorModel()
    private var sampler: Sampler?
    private var statusBar: StatusBarManager?
    private var settingsWindowController: SettingsWindowController?
    private var refreshIntervalObserver: AnyCancellable?

    func applicationDidFinishLaunching(_: Notification) {
        #if FAN_LOCAL_STATUS
            monitorModel.fan = .unavailable
            FanLabModel.shared.refreshIfChanged()
        #endif
        // 状态栏 + 下拉浮窗
        let bar = StatusBarManager(settingsModel: settingsModel, monitorModel: monitorModel)
        bar.onOpenSettings = { [weak self] in self?.showSettings() }
        bar.onQuit = { NSApplication.shared.terminate(nil) }
        bar.shouldShowPopover = { [weak self] in
            guard self?.settingsWindowController?.isVisible != true else {
                self?.settingsWindowController?.show()
                return false
            }
            return true
        }
        statusBar = bar

        // @Published 订阅立即发送当前间隔，首次启动也只走这里。
        refreshIntervalObserver = settingsModel.$value
            .map(\.refreshIntervalSeconds)
            .removeDuplicates()
            .sink { [weak self] interval in
                self?.updateSamplerInterval(interval)
            }

        #if FAN_LAB
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(stopFan), name: NSWorkspace.willSleepNotification, object: nil
            )
        #endif
        // B4：监听系统唤醒，重置采集基线，丢弃下一次差值
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake),
            name: NSWorkspace.didWakeNotification, object: nil
        )
    }

    private func startSampler(interval: TimeInterval) {
        let model = monitorModel
        let mon = monitor
        let sampler = Sampler(interval: interval, monitor: mon) { [weak model] sample in
            Task { @MainActor in
                #if FAN_LOCAL_STATUS
                    let fan = FanLabModel.shared
                    await fan.tick()
                    model?.fan = fan.reading
                #endif
                model?.sample = sample
            }
        }
        sampler.start()
        self.sampler = sampler
    }

    private func updateSamplerInterval(_ interval: TimeInterval) {
        sampler?.stop()
        startSampler(interval: interval)
    }

    #if FAN_LAB
        @objc private func stopFan() {
            FanLabModel.shared.suspend()
        }
    #endif

    func applicationWillTerminate(_: Notification) {
        #if FAN_LAB
            stopFan()
        #endif
        sampler?.stop()
        statusBar?.shutdown()
        refreshIntervalObserver?.cancel()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc func didWake() {
        #if FAN_LAB
            FanLabModel.shared.wake()
        #endif
        Task { await monitor.resetAfterWake() }
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        showSettings()
        return false
    }

    func showSettings() {
        if settingsWindowController == nil {
            let controller = SettingsWindowController(settingsModel: settingsModel)
            controller.onClose = { [weak self] in
                self?.settingsWindowController = nil
            }
            settingsWindowController = controller
        }
        statusBar?.closePopover()
        settingsWindowController?.show()
    }
}
