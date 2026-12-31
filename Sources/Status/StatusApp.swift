import AppKit
import ServiceManagement

/// 程序化 AppKit 入口。`@MainActor` 满足 Swift 6 下对 NSApplication（MainActor）的访问。
/// `setActivationPolicy(.accessory)` 实现 menu-bar-only（不进 Dock），运行期等价 LSUIElement。
@main
struct StatusApp {
    @MainActor
    static func main() {
        // 安装后可从该副本核对或显式注册登录项，不启动第二份菜单栏应用。
        let isSettings = Bundle.main.bundleIdentifier?.hasSuffix(".settings") == true
        if !isSettings, CommandLine.arguments.count == 2,
           let command = CommandLine.arguments.last, ["--login-item-status", "--enable-login-item"].contains(command)
        {
            let service = InstalledLoginItem(url: Bundle.main.bundleURL)
            guard service.canManage else { print("请从应用程序目录执行。"); exit(1) }
            if command == "--enable-login-item", service.status != .enabled, service.status != .requiresApproval {
                do {
                    try service.register()
                } catch {
                    print(error as NSError)
                }
            }
            print("Login item:", service.status.rawValue, "Path:", service.url.path)
            exit(service.status == .enabled ? 0 : 1)
        }
        let app = NSApplication.shared
        let delegate: NSApplicationDelegate = isSettings
            ? SettingsClient() : AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
