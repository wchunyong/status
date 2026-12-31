#if FAN_LAB
    import AppKit
    import Combine
    import FanLink
    import ServiceManagement

    /// mouseDown can return before tracking completes. Keep input nonmodal so the
    /// main actor keeps receiving fan samples even during a long drag.
    final class SpeedSlider: NSSlider {
        private(set) var dragging = false
        var commit: ((Int) -> Void)?
        var snapped: Int {
            Int((doubleValue / 50).rounded()) * 50
        }

        private var offset: CGFloat = 0
        private var inset: CGFloat = 0

        override var isEnabled: Bool {
            didSet { if !isEnabled { dragging = false } }
        }

        override func mouseDown(with event: NSEvent) {
            guard isEnabled else { return }
            let knob = (cell as? NSSliderCell)?.knobRect(flipped: isFlipped) ?? .zero
            inset = min(bounds.width / 2, knob.width / 2)
            let x = convert(event.locationInWindow, from: nil).x
            offset = abs(x - knob.midX) <= inset ? x - knob.midX : 0
            dragging = true
            mouseDragged(with: event)
        }

        override func mouseDragged(with event: NSEvent) {
            guard dragging, isEnabled, bounds.width > 2 * inset else { return }
            let x = convert(event.locationInWindow, from: nil).x - offset
            let fraction = min(1, max(0, (x - bounds.minX - inset) / (bounds.width - 2 * inset)))
            let previous = snapped
            doubleValue = minValue + fraction * (maxValue - minValue)
            if previous != snapped { sendAction(action, to: target) }
        }

        override func mouseUp(with event: NSEvent) {
            guard dragging, isEnabled else { return }
            mouseDragged(with: event)
            dragging = false
            integerValue = snapped
            commit?(snapped)
        }
    }

    final class FanLabView: SettingsPane {
        private let panel: FanPanel
        private var model: FanPanelState {
            panel.state
        }

        private let temperature = NSTextField(labelWithString: "")
        private let speed = NSTextField(labelWithString: "")
        private let control = NSSwitch()
        private let modes = [FanMode.temperature, .fixed]
        private lazy var picker = segments(modes.map(\.title))
        private let slider = SpeedSlider()
        private let rpm = NSTextField(labelWithString: "")
        private let stepper = NSStepper()
        private let notice = NSTextField(wrappingLabelWithString: "")
        private let approve = NSButton(title: "前往批准", target: nil, action: nil)
        private var changes: AnyCancellable?

        convenience init(model: FanLabModel) {
            self.init(panel: FanPanel(model: model))
        }

        init(panel: FanPanel) {
            self.panel = panel
            super.init(frame: NSRect(x: 0, y: 0, width: 500, height: 324))
            metric(temperature, "thermometer.medium", "CPU 均温", .systemOrange, 24)
            metric(speed, "fan.fill", "实际转速", .systemBlue, 256)
            let service = NSButton(title: "服务", target: nil, action: nil)
            service.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "风扇服务")
            service.imagePosition = .imageOnly
            service.isBordered = false
            bind(service) { [weak self] in self?.showService($0) }
            service.contentTintColor = .secondaryLabelColor
            place(service, 432, 136, 32, 32)
            control.setAccessibilityLabel("风扇控制")
            bind(control) { sender in panel.send(.control(sender.state == .on)) }
            place(control, 42, 139, 54, 26)
            let title = NSTextField(labelWithString: "风扇控制")
            title.font = .boldSystemFont(ofSize: 13)
            place(title, 108, 142, 180, 22)
            bind(picker) { [weak self] sender in
                guard let self, modes.indices.contains(sender.selectedSegment) else { return }
                panel.send(.mode(modes[sender.selectedSegment]))
            }
            place(picker, 40, 182, 420, 34)
            setupSlider()
            notice.textColor = .secondaryLabelColor
            notice.font = .systemFont(ofSize: 12)
            bind(approve) { _ in SMAppService.openSystemSettingsLoginItems() }
            sync(panel.state)
            changes = panel.$state.dropFirst().sink { [weak self] in self?.sync($0) }
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            nil
        }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            NSColor.labelColor.withAlphaComponent(0.05).setFill()
            for x: CGFloat in [24, 256] {
                let rect = NSRect(x: x, y: 14, width: 220, height: 94)
                NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12).fill()
            }
        }

        private func update(_ field: NSTextField, _ text: String) {
            guard field.stringValue != text else { return }
            let value = NSMutableAttributedString(string: text, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 27, weight: .semibold),
                .foregroundColor: NSColor.labelColor,
            ])
            let unit = (text as NSString).range(of: " ")
            if unit.location != NSNotFound {
                value.addAttributes([.font: NSFont.systemFont(ofSize: 15, weight: .medium),
                                     .foregroundColor: NSColor.secondaryLabelColor],
                                    range: NSRange(location: unit.location + 1, length: value.length - unit.location - 1))
            }
            field.attributedStringValue = value
        }

        private func metric(_ field: NSTextField, _ symbol: String, _ title: String, _ color: NSColor, _ x: CGFloat) {
            let image = NSImageView()
            image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            image.symbolConfiguration = .init(pointSize: 15, weight: .semibold)
            image.contentTintColor = color
            place(image, x + 16, 28, 20, 20)
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 12, weight: .medium)
            label.textColor = .secondaryLabelColor
            place(label, x + 42, 30, 138, 19)
            place(field, x + 16, 52, 188, 40)
        }

        private func setupSlider() {
            slider.minValue = 1350
            slider.maxValue = 2500
            slider.altIncrementValue = 50
            slider.isContinuous = true
            slider.setAccessibilityLabel("目标转速")
            slider.commit = { [weak self] in self?.submit($0) }
            bind(slider) { [weak self] sender in
                if sender.dragging { self?.preview(sender.snapped) } else { self?.submit(sender.snapped) }
            }
            place(slider, 42, 230, 286, 30)
            rpm.alignment = .right
            rpm.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
            place(rpm, 338, 236, 88, 20)
            stepper.minValue = slider.minValue
            stepper.maxValue = slider.maxValue
            stepper.increment = 50
            stepper.valueWraps = false
            stepper.setAccessibilityLabel("目标转速")
            bind(stepper) { [weak self] in self?.submit($0.integerValue) }
            place(stepper, 436, 231, 24, 28)
        }

        private func preview(_ value: Int) {
            let text = "\(value) RPM"
            if rpm.stringValue != text { rpm.stringValue = text }
        }

        private func submit(_ value: Int) {
            if model.canEdit, model.preferredMode == .fixed {
                preview(value)
                panel.send(.speed(value))
            }
        }

        private func sync(_ model: FanPanelState) {
            let degrees = model.reading.mean.map { String(format: "%.1f °C", $0) } ?? "— °C"
            update(temperature, degrees)
            update(speed, model.reading.speed)
            let fixed = model.preferredMode == .fixed
            let active: NSControl.StateValue = model.controlOn ? .on : .off
            if control.state != active { control.state = active }
            control.isEnabled = model.canApply
            let selection = model.controlOn ? (fixed ? 1 : 0) : -1
            if picker.selectedSegment != selection { picker.selectedSegment = selection }
            picker.isEnabled = model.canEdit
            for field: NSControl in [slider, rpm, stepper] {
                field.isHidden = !fixed
                field.isEnabled = model.canEdit && fixed
            }
            rpm.textColor = model.canEdit ? .labelColor : .disabledControlTextColor
            if !slider.dragging {
                if slider.doubleValue != Double(model.rpm) { slider.integerValue = model.rpm }
                stepper.integerValue = model.rpm
                preview(model.rpm)
            }
            let height: CGFloat = fixed ? 154 : 110
            if card.height != height {
                card = NSRect(x: 24, y: 122, width: 452, height: height)
                place(notice, 38, card.maxY + 12, 332, 34)
                place(approve, 378, card.maxY + 6, 88, 30)
            }
            approve.isHidden = !model.pending
            let limit = FanIdentity.sessionSeconds.map { "限时 \($0) 秒" } ?? ""
            notice.stringValue = model.notice.isEmpty ? limit : model.notice
        }

        private func showService(_ sender: NSButton) {
            let menu = NSMenu()
            menu.autoenablesItems = false
            let action = menu.addItem(withTitle: model.serviceAction, action: #selector(configure), keyEquivalent: "")
            action.target = self
            action.isEnabled = !model.running
            menu.addItem(withTitle: "登录项与扩展…", action: #selector(openSettings), keyEquivalent: "").target = self
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
        }

        @objc private func configure() {
            panel.send(.configure)
        }

        @objc private func openSettings() {
            SMAppService.openSystemSettingsLoginItems()
        }
    }
#endif
