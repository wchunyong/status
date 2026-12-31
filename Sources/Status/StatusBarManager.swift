import AppKit
import StatusCore
import SwiftUI

/// 系统菜单栏按钮承载双行模板图。仅展开详情时创建 SwiftUI 内容。
@MainActor
final class StatusBarManager: NSObject {
    private enum Layout {
        static let buttonPadding: CGFloat = 8
        static let panelWidth: CGFloat = 280
        static let fallbackPanelHeight: CGFloat = 392
        static let screenPadding: CGFloat = 8
        static let menuBarGap: CGFloat = 6
    }

    var onOpenSettings: (() -> Void)?
    var onQuit: (() -> Void)?
    var settingsOpen: (() -> Bool)?

    private let statusItem: NSStatusItem
    private var renderer: StatusBarRenderer?
    private let settingsModel: SettingsModel
    private let monitorModel: MonitorModel
    private let powerControllerViewModel: PowerControllerViewModel
    private var detailPanel: NSPanel?
    private var localEventMonitor: Any?
    private var globalEventMonitor: Any?

    init(settingsModel: SettingsModel, monitorModel: MonitorModel) {
        self.settingsModel = settingsModel
        self.monitorModel = monitorModel
        powerControllerViewModel = PowerControllerViewModel(settings: settingsModel)
        let initial = StatusBarItemContent(sample: monitorModel.sample, settings: settingsModel.value, fan: monitorModel.fan)
        statusItem = NSStatusBar.system.statusItem(withLength: initial.imageSize.width + Layout.buttonPadding)
        super.init()
        // macOS 27 首次布局期间访问 button 会触发 AppKit 递归布局。
        // 让状态项先完成挂载，再订阅最新快照，避免首帧重复绘制。
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100)) { [weak self] in
            self?.configureButton()
        }
    }

    private func configureButton() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(togglePopover)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.imagePosition = .imageOnly
        renderer = StatusBarRenderer(monitor: monitorModel, settings: settingsModel) { [weak statusItem, weak button] content in
            let length = content.imageSize.width + Layout.buttonPadding
            if statusItem?.length != length { statusItem?.length = length }
            button?.image = content.image()
            button?.setAccessibilityLabel(content.accessibilityText)
        }
    }

    func shutdown() {
        closePopover()
        powerControllerViewModel.shutdown()
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    // MARK: 浮窗

    @objc private func togglePopover() {
        if NSApp.currentEvent?.type == .rightMouseUp || settingsOpen?() == true {
            openSettings()
            return
        }
        if detailPanel?.isVisible == true {
            closePopover()
            return
        }
        let panel = DetailPanelView(
            monitor: monitorModel,
            settings: settingsModel,
            powerController: powerControllerViewModel,
            onOpenSettings: { [weak self] in self?.openSettings() },
            onQuit: { [weak self] in self?.onQuit?() }
        )
        let hosting = NSHostingController(rootView: panel)
        let size = panelSize(for: hosting)
        let window = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hosting
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.level = .popUpMenu
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        window.setFrame(panelFrame(size: size), display: true)
        detailPanel = window
        installDismissMonitors()
        window.orderFrontRegardless()
    }

    private func openSettings() {
        // Finish delivering the button event before releasing its hosting controller.
        DispatchQueue.main.async { [weak self] in
            self?.closePopover()
            self?.onOpenSettings?()
        }
    }

    func closePopover() {
        detailPanel?.orderOut(nil)
        detailPanel = nil
        removeDismissMonitors()
    }

    private func panelFrame(size: NSSize) -> NSRect {
        let button = statusItem.button
        let screen = button?.window?.screen ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? .zero
        let statusFrame = button.flatMap { $0.window?.convertToScreen($0.convert($0.bounds, to: nil)) }
        let preferredMidX = statusFrame?.midX ?? visibleFrame.midX
        let x = min(
            max(preferredMidX - size.width / 2, visibleFrame.minX + Layout.screenPadding),
            visibleFrame.maxX - size.width - Layout.screenPadding
        )
        return NSRect(
            x: x,
            y: visibleFrame.maxY - size.height - Layout.menuBarGap,
            width: size.width,
            height: size.height
        )
    }

    private func panelSize(for hosting: NSHostingController<DetailPanelView>) -> NSSize {
        hosting.view.frame.size = NSSize(width: Layout.panelWidth, height: Layout.fallbackPanelHeight)
        hosting.view.layoutSubtreeIfNeeded()
        let measured = hosting.sizeThatFits(in: NSSize(width: Layout.panelWidth, height: CGFloat.greatestFiniteMagnitude))
        let height = measured.height.isFinite && measured.height > 100
            ? measured.height
            : Layout.fallbackPanelHeight
        return NSSize(width: Layout.panelWidth, height: ceil(height))
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        let localMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .keyDown]
        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: localMask) { [weak self] event in
            if event.window !== self?.detailPanel, event.window !== self?.statusItem.button?.window {
                self?.closePopover()
            }
            return event
        }
        globalEventMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self, weak panel = detailPanel] _ in
            Task { @MainActor in
                guard let panel, self?.detailPanel === panel else { return }
                self?.closePopover()
            }
        }
    }

    private func removeDismissMonitors() {
        if let localEventMonitor {
            NSEvent.removeMonitor(localEventMonitor)
            self.localEventMonitor = nil
        }
        if let globalEventMonitor {
            NSEvent.removeMonitor(globalEventMonitor)
            self.globalEventMonitor = nil
        }
    }
}
