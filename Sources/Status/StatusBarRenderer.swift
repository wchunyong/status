import AppKit
import Combine
import StatusCore

/// 标准 NSStatusBarButton 持有模板图，宽度随图像尺寸自动调整。
@MainActor
final class StatusBarRenderer {
    private var observer: AnyCancellable?

    init(monitor: MonitorModel, settings: SettingsModel, render: @escaping (StatusBarItemContent) -> Void) {
        observer = monitor.$sample.combineLatest(settings.$value)
            .map { [weak monitor] in StatusBarItemContent(sample: $0, settings: $1, fan: monitor?.fan) }
            .removeDuplicates()
            .sink(receiveValue: render)
    }
}
