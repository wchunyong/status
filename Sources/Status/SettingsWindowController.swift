import AppKit
import SwiftUI

/// 用 NSWindow + NSHostingController 承载 SwiftUI 设置界面（R-016/R-017）。
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    var onClose: (() -> Void)?

    private var controller: NSWindowController?

    var isVisible: Bool {
        controller?.window?.isVisible ?? false
    }

    init(settingsModel: SettingsModel) {
        let hosting = NSHostingController(rootView: SettingsView(model: settingsModel))
        let size = NSSize(width: 500, height: 380)
        hosting.view.frame.size = size
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.contentViewController = hosting
        window.title = "Status 设置"
        window.isReleasedWhenClosed = false
        window.center()
        super.init()
        window.delegate = self
        controller = NSWindowController(window: window)
    }

    func show() {
        controller?.showWindow(nil)
        controller?.window?.makeKeyAndOrderFront(nil)
        NSApp?.activate()
    }

    func windowWillClose(_: Notification) {
        controller = nil
        onClose?()
    }
}
