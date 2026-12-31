#if FAN_LAB
    import Combine
    import Foundation

    enum FanAction: Codable {
        case show, hide, refresh, configure
        case control(Bool)
        case mode(FanMode)
        case speed(Int)
    }

    /// Values for rendering only. The short-lived process never starts a controller.
    struct FanPanelState: Codable, Equatable {
        var reading = FanReading.unavailable
        var preferredMode = FanMode.temperature
        var rpm = 1800
        var controlOn = false
        var canApply = false
        var canEdit = false
        var pending = false
        var running = false
        var notice = ""
        var serviceAction = ""

        init() {}

        @MainActor
        init(_ model: FanLabModel) {
            reading = model.reading
            preferredMode = model.preferredMode
            rpm = model.draft.rpm
            controlOn = model.controlOn
            canApply = model.canApply
            canEdit = model.canEdit
            pending = model.pending
            running = model.running
            notice = model.notice
            serviceAction = model.serviceAction
        }
    }

    extension FanLabModel {
        func perform(_ action: FanAction) {
            switch action {
            case .show: refresh()
            case .hide: break
            case .refresh: refreshIfChanged()
            case .configure: configure()
            case let .control(enabled): setControl(enabled)
            case let .mode(mode): edit { $0.mode = mode }
            case let .speed(value):
                guard preferredMode == .fixed else { return }
                edit { $0.rpm = value }
            }
        }
    }

    @MainActor
    final class FanPanel {
        @Published var state = FanPanelState()
        let send: (FanAction) -> Void
        private var changes: AnyCancellable?

        init(send: @escaping (FanAction) -> Void) {
            self.send = send
        }

        convenience init(model: FanLabModel) {
            self.init(send: model.perform)
            state = FanPanelState(model)
            changes = model.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
                self?.state = FanPanelState(model)
            }
        }
    }
#endif
