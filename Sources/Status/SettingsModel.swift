import AppKit
import Combine
import ServiceManagement
import StatusCore

/// 设置的可观察模型（SwiftUI 绑定用）。`@MainActor`，所有访问在主线程（B8）。
///
/// 持久化是本模型的不变式：任何对 `value` 的变更（无论来自设置窗口、浮窗快捷控制，
/// 还是未来的其它入口）都经 `$value` 订阅立即写回 `SettingsStore`。此前仅
/// `SettingsView.onChange` 挂载时才持久化，从浮窗改「屏幕常亮」会丢失（P1）。
@MainActor
final class SettingsModel: ObservableObject {
    @Published var value: StatusSettings
    #if FAN_LAB
        lazy var fanPanel = FanPanel(model: .shared)
    #endif
    private let remote: SettingsChannel?
    private let remoteCanManage: Bool
    var onLoginChanged: (() -> Void)?
    private let store: SettingsStore
    private var subscriptions = Set<AnyCancellable>()

    private let loginItem: any LoginItemService
    @Published private(set) var loginItemMessage: String?

    /// 登录项以系统为准，启动和返回设置页时仅同步状态，不自动注册。
    var canManageLoginItem: Bool {
        remote == nil ? loginItem.canManage : remoteCanManage
    }

    func updateLogin(_ enabled: Bool, message: String?) {
        guard remote != nil else { return }
        if value.launchAtLogin != enabled { value.launchAtLogin = enabled }
        loginItemMessage = message
        onLoginChanged?()
    }

    func refreshLoginItem() {
        if let remote {
            remote.send(.login(nil))
            return
        }
        guard canManageLoginItem else {
            loginItemMessage = "请将 Status 移入「应用程序」后再管理登录项。"
            return
        }
        let status = loginItem.status
        let enabled = status == .enabled
        if value.launchAtLogin != enabled { value.launchAtLogin = enabled }
        switch status {
        case .requiresApproval:
            loginItemMessage = "请在系统设置的「登录项」中允许 Status。"
        case .notFound:
            loginItemMessage = "系统未找到此副本的登录项。开启开关可重新注册。"
        default:
            loginItemMessage = nil
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        if let remote {
            remote.send(.login(enabled))
            return
        }
        refreshLoginItem()
        guard canManageLoginItem, enabled != value.launchAtLogin else { return }
        if enabled, loginItem.status == .requiresApproval { return }
        do {
            if enabled {
                try loginItem.register()
            } else {
                try loginItem.unregister()
            }
            refreshLoginItem()
            if value.launchAtLogin != enabled, loginItemMessage == nil {
                loginItemMessage = "系统尚未应用更改，请检查登录项设置。"
            }
        } catch {
            refreshLoginItem()
            if loginItem.status != .requiresApproval, value.launchAtLogin != enabled {
                let recovery = enabled && loginItem.status == .notFound
                    ? " 如果「登录时打开」中有旧的 Status，请移除旧条目后再开启。"
                    : ""
                loginItemMessage = "无法更改登录项：\(error.localizedDescription)" + recovery
            }
        }
    }

    init(store: SettingsStore, loginItem: any LoginItemService = InstalledLoginItem(url: Bundle.main.bundleURL),
         remote: SettingsChannel? = nil, initial: StatusSettings? = nil, canManage: Bool = false, message: String? = nil)
    {
        self.remote = remote
        remoteCanManage = canManage
        loginItemMessage = message
        self.loginItem = loginItem
        self.store = store
        value = initial ?? store.load()
        applyAppearance()
        // P1：value 任一变更立即落盘 + 外观实时生效。
        // dropFirst 跳过 init 加载的首次发射；removeDuplicates 避免等值重复写回。
        $value
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] newValue in self?.persist(newValue) }
            .store(in: &subscriptions)
        if remote == nil { refreshLoginItem() }
    }

    func reload() {
        value = store.load()
        refreshLoginItem()
        applyAppearance()
    }

    /// 显式持久化（保留给未走 `@Published` 的路径）。
    func persist() {
        persist(value)
    }

    private func persist(_ settings: StatusSettings) {
        if let remote { remote.send(.settings(settings)) } else { store.save(settings) }
        applyAppearance(settings)
    }

    func applyAppearance() {
        applyAppearance(value)
    }

    /// 参数化：`@Published` 在 willSet 发射，此时 `self.value` 可能尚未更新；
    /// 直接传入新值避免读到旧外观。
    private func applyAppearance(_ settings: StatusSettings) {
        switch settings.appearance {
        case .system:
            if NSApp?.appearance != nil { NSApp?.appearance = nil }
        case .light:
            NSApp?.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp?.appearance = NSAppearance(named: .darkAqua)
        }
    }
}
