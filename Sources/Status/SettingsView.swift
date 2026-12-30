import AppKit
import ServiceManagement
import StatusCore

/// Fixed-size settings panes. Only the selected pane owns controls and callbacks.
class SettingsPane: NSView {
    override var isFlipped: Bool {
        true
    }

    override var fittingSize: NSSize {
        frame.size
    }

    private var actions: [ObjectIdentifier: (NSControl) -> Void] = [:]
    var card: NSRect = .zero {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.intersection(dirtyRect).fill()
        if !card.isEmpty {
            NSColor.labelColor.withAlphaComponent(0.05).setFill()
            NSBezierPath(roundedRect: card, xRadius: 12, yRadius: 12).fill()
        }
    }

    func place(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
        view.frame = NSRect(x: x, y: y, width: width, height: height)
        addSubview(view)
    }

    func bind<T: NSControl>(_ control: T, _ action: @escaping (T) -> Void) {
        actions[ObjectIdentifier(control)] = { if let sender = $0 as? T { action(sender) } }
        control.target = self
        control.action = #selector(invoke)
    }

    @objc private func invoke(_ sender: NSControl) {
        actions[ObjectIdentifier(sender)]?(sender)
    }

    func segments(_ labels: [String]) -> NSSegmentedControl {
        let tabs = NSSegmentedControl(labels: labels, trackingMode: .selectOne, target: nil, action: nil)
        tabs.segmentStyle = .rounded
        tabs.controlSize = .large
        tabs.segmentDistribution = .fillEqually
        return tabs
    }
}

final class SettingsView: SettingsPane {
    enum Page: String, CaseIterable {
        case general = "通用"
        case network = "网络"
        case memory = "内存"
        case cpu = "CPU"
        #if FAN_LAB
            case fan = "风扇"
        #endif
        case display = "显示"
    }

    private let model: SettingsModel
    private var page: Page
    private var pane: SettingsPane?

    init(model: SettingsModel, page: Page = .general) {
        self.model = model
        self.page = page
        super.init(frame: NSRect(x: 0, y: 0, width: 500, height: 380))
        let tabs = segments(Page.allCases.map(\.rawValue))
        tabs.selectedSegment = Page.allCases.firstIndex(of: page) ?? 0
        bind(tabs) { [weak self] sender in
            guard Page.allCases.indices.contains(sender.selectedSegment) else { return }
            self?.page = Page.allCases[sender.selectedSegment]
            if self?.page == .general { model.refreshLoginItem() }
            self?.showPage()
        }
        place(tabs, 24, 18, 452, 34)
        model.onLoginChanged = { [weak self] in
            if self?.page == .general { self?.showPage() }
        }
        showPage()
        NotificationCenter.default.addObserver(self, selector: #selector(activated),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    @objc private func activated() {
        if page == .general {
            let old = (model.loginItemMessage, model.value.launchAtLogin)
            model.refreshLoginItem()
            if old != (model.loginItemMessage, model.value.launchAtLogin) { showPage() }
        }
        #if FAN_LAB
            if page == .fan { model.fanPanel.send(.refresh) }
        #endif
    }

    private func showPage() {
        #if FAN_LAB
            if pane is FanLabView, page != .fan { model.fanPanel.send(.hide) }
        #endif
        pane?.removeFromSuperview()
        let content: SettingsPane
        switch page {
        #if FAN_LAB
            case .fan:
                model.fanPanel.send(.show)
                content = FanLabView(panel: model.fanPanel)
        #endif
        default:
            let form = PreferencesPane()
            form.reload = { [weak self] in self?.showPage() }
            form.configure(page, model)
            content = form
        }
        place(content, 0, 56, 500, 324)
        pane = content
    }
}

private final class PreferencesPane: SettingsPane {
    var reload: (() -> Void)?
    private var y: CGFloat = 22

    func configure(_ page: SettingsView.Page, _ model: SettingsModel) {
        switch page {
        case .general:
            picker("刷新间隔", model.value.refreshIntervalSeconds, [("1 秒", 1.0), ("2 秒", 2.0), ("5 秒", 5.0)]) {
                model.value.refreshIntervalSeconds = $0
            }
            picker("外观", model.value.appearance, [("跟随系统", .system), ("浅色", .light), ("深色", .dark)]) {
                model.value.appearance = $0
            }
            login(model)
        case .network:
            picker("速率单位", model.value.networkUnit,
                   [("自动", .auto), ("KB/s", .kbs), ("MB/s", .mbs), ("Kbps", .kbps), ("Mbps", .mbps)])
            {
                model.value.networkUnit = $0
            }
            toggle("显示方向箭头（↓↑）", model.value.showNetworkArrows) { model.value.showNetworkArrows = $0 }
        case .memory:
            picker("显示单位", model.value.memoryUnit, [("自动 GB/MB", .autoGB), ("GB", .gb), ("MB", .mb)]) {
                model.value.memoryUnit = $0
            }
            picker("显示格式", model.value.memoryFormat, [("仅已用", .usedOnly), ("已用 / 总量", .usedOfTotal), ("百分比", .percent)]) {
                model.value.memoryFormat = $0
            }
        case .cpu:
            toggle("显示单核占用（详情浮窗）", model.value.showCPUPerCore) { model.value.showCPUPerCore = $0 }
        case .display:
            display(model)
        #if FAN_LAB
            case .fan: return
            #endif
        }
        card = NSRect(x: 24, y: 14, width: 452, height: y - 14)
    }

    private func login(_ model: SettingsModel) {
        let enabled = model.canManageLoginItem
        toggle("开机自启动", enabled && model.value.launchAtLogin, enabled: enabled) { [weak self] active in
            model.setLaunchAtLogin(active)
            self?.reload?()
        }
        guard let message = model.loginItemMessage else { return }
        let label = NSTextField(wrappingLabelWithString: message)
        label.font = .systemFont(ofSize: 12)
        place(label, 38, y + 10, 424, 72)
        let button = NSButton(title: "打开登录项设置", target: nil, action: nil)
        bind(button) { _ in SMAppService.openSystemSettingsLoginItems() }
        place(button, 36, y + 88, 136, 30)
    }

    private func picker<T: Equatable>(_ name: String, _ value: T, _ options: [(String, T)], set: @escaping (T) -> Void) {
        let popup = NSPopUpButton()
        popup.addItems(withTitles: options.map(\.0))
        popup.selectItem(at: options.firstIndex { $0.1 == value } ?? 0)
        popup.setAccessibilityLabel(name)
        bind(popup) { set(options[$0.indexOfSelectedItem].1) }
        place(popup, 302, y + 4, 160, 30)
        title(name)
    }

    private func title(_ name: String) {
        place(NSTextField(labelWithString: name), 40, y + 10, 250, 20)
        y += 40
    }

    private func toggle(_ name: String, _ active: Bool, enabled: Bool = true, x: CGFloat = 422,
                        set: @escaping (Bool) -> Void)
    {
        let control = NSSwitch()
        control.state = active ? .on : .off
        control.isEnabled = enabled
        control.setAccessibilityLabel(name)
        bind(control) { set($0.state == .on) }
        place(control, x, y + 6, 38, 26)
        title(name)
    }

    private func display(_ model: SettingsModel) {
        #if FAN_LOCAL_STATUS
            let fan = true
        #else
            let fan = false
        #endif
        let order = model.value.menuOrder(includingFan: fan)
        let visible = model.value.visibleItems(includingFan: fan)
        let heading = NSTextField(labelWithString: "菜单栏顺序与显隐")
        heading.font = .boldSystemFont(ofSize: 12)
        heading.textColor = .secondaryLabelColor
        place(heading, 40, y + 6, 250, 20)
        y += 28
        for item in order {
            for up in [true, false] {
                let name = (up ? "上移" : "下移") + item.title
                let image = NSImage(systemSymbolName: up ? "chevron.up" : "chevron.down", accessibilityDescription: name)
                let button = NSButton(image: image ?? NSImage(), target: nil, action: nil)
                button.isEnabled = item != (up ? order.first : order.last)
                bind(button) { [weak self] _ in
                    model.value.move(item, by: up ? -1 : 1, includingFan: fan)
                    self?.reload?()
                }
                place(button, up ? 384 : 426, y + 4, 36, 30)
            }
            toggle(item.title, visible.contains(item), enabled: visible != [item], x: 326) { [weak self] active in
                model.value.setVisible(active, item: item, includingFan: fan)
                self?.reload?()
            }
        }
        y += 10
        toggle("紧凑模式", model.value.compactMode) { model.value.compactMode = $0 }
    }
}

private extension StatusItem {
    var title: String {
        switch self {
        case .network: "网络"
        case .memory: "内存"
        case .cpu: "CPU"
        case .fan: "风扇"
        }
    }
}
