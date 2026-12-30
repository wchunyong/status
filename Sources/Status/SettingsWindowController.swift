import AppKit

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

/// 设置窗口只在可见期间持有控件和订阅。
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    var onClose: (() -> Void)?

    private var controller: NSWindowController?

    init(settingsModel: SettingsModel) {
        let content = SettingsView(model: settingsModel)
        let size = content.frame.size
        let window = SettingsWindow(contentRect: NSRect(origin: .zero, size: size),
                                    styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.contentView = content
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
        controller?.window?.delegate = nil
        controller?.window?.contentView = nil
        controller = nil
        onClose?()
        onClose = nil
        if NSApp.activationPolicy() == .regular { NSApp.setActivationPolicy(.accessory) }
    }
}
