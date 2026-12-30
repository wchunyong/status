import AppKit
import SwiftUI

private final class SettingsWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w"
        {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// 用 NSWindow + NSHostingController 承载 SwiftUI 设置界面（R-016/R-017）。
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    var onClose: (() -> Void)?

    private var controller: NSWindowController?

    init(settingsModel: SettingsModel) {
        let hosting = NSHostingController(rootView: SettingsView(model: settingsModel))
        let size = NSSize(width: 500, height: 380)
        hosting.view.frame.size = size
        let window = SettingsWindow(contentRect: NSRect(origin: .zero, size: size),
                                    styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.contentViewController = hosting
        window.title = "Status 设置"
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.isRestorable = false
        window.center()
        super.init()
        window.delegate = self
        controller = NSWindowController(window: window)
    }

    func show() {
        guard let window = controller?.window else { return }
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if NSApp.isHidden { NSApp.unhide(nil) }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        // The activation policy transition and menu tracking finish on the next run loop.
        DispatchQueue.main.async { [weak self] in
            guard let window = self?.controller?.window, !window.isMiniaturized else { return }
            if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
            window.orderFrontRegardless()
            window.makeKeyAndOrderFront(nil)
        }
    }

    func windowWillClose(_: Notification) {
        controller = nil
        onClose?()
        NSApp.setActivationPolicy(.accessory)
    }
}
