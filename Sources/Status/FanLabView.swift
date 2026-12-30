#if FAN_LAB
    import FanLink
    import ServiceManagement
    import SwiftUI

    struct FanLabView: View {
        @ObservedObject var model: FanLabModel

        var body: some View {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Image(systemName: "fan.fill").foregroundStyle(.tint)
                    Text("温控实验").font(.headline)
                    Spacer()
                    Text(model.readout).monospacedDigit()
                    Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(model.running).accessibilityLabel("刷新风扇读数")
                }
                Divider()
                Group {
                    Stepper("起始温度  \(model.low) °C", value: $model.low, in: 40 ... 55)
                    Stepper("曲线终点  \(model.high) °C", value: $model.high, in: 75 ... 90)
                }
                .disabled(model.running)
                Text("1350–2500 RPM · 峰值超过 78 °C 停止。关闭设置后继续，休眠或退出时交还系统。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                HStack {
                    Text(model.message).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if model.pending {
                        Button("前往批准") { SMAppService.openSystemSettingsLoginItems() }
                    }
                    Button(model.serviceAction) { model.configure() }.disabled(model.running)
                    Button(model.running ? "交还系统" : "运行 60 秒") {
                        if model.running { model.stop() } else { model.start() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.running && (!model.canStart || !model.enabled))
                }
            }
            .padding(28)
            .onAppear { model.refresh() }
        }
    }

    @MainActor
    final class FanLabModel: ObservableObject {
        static let shared = FanLabModel()
        @Published var low = 49
        @Published var high = 90
        @Published var readout = "—"
        @Published var message = "请先退出其他风扇控制工具。"
        @Published private(set) var running = false
        @Published private(set) var canStart = false
        @Published private var status = SMAppService.Status.notRegistered
        private let service = SMAppService.daemon(plistName: FanIdentity.helper + ".plist")
        private var session: FanLauncher?
        private var revision = 0
        let installed: Bool = {
            let app = Bundle.main.bundleURL
            guard app.deletingLastPathComponent().path == "/Applications",
                  Bundle.main.bundleIdentifier == FanIdentity.app else { return false }
            let helper = app.appendingPathComponent("Contents/MacOS/FanProbe")
            return (try? protectedHelper(at: helper.path)) != nil
        }()

        var pending: Bool {
            status == .requiresApproval
        }

        var enabled: Bool {
            installed && status == .enabled
        }

        var serviceAction: String {
            status == .enabled || pending ? "移除服务" : "启用服务"
        }

        func configure() {
            guard !running else { return }
            do {
                switch service.status {
                case .enabled, .requiresApproval: try service.unregister()
                default:
                    guard installed else {
                        revision += 1
                        message = "需管理员将实验包安装到 /Applications，详见实验说明。"
                        return
                    }
                    try service.register()
                }
                refresh()
            } catch {
                status = service.status
                message = "操作失败，请检查系统登录项和实验包签名。"
            }
        }

        @discardableResult
        func apply(_ sample: FanSample?) -> Bool {
            canStart = sample?.canStart == true
            guard let sample else {
                readout = "—"
                message = "无法读取风扇，已停用控制。"
                return false
            }
            readout = String(format: "%.1f °C   %.0f RPM", sample.mean, sample.rpm)
            message = canStart ? "当前由系统控制。请保持其他风扇工具关闭。" : "请退出其他风扇工具，待系统低速运行后刷新。"
            return sample.mode == 0
        }

        private nonisolated static func read() -> FanSample? {
            try? FanReader(SMC()).sample()
        }

        func refresh() {
            guard !running else { return }
            status = service.status
            revision += 1
            let token = revision
            canStart = false
            Task {
                let sample = await Task.detached(priority: .utility) { Self.read() }.value
                if revision == token { apply(sample) }
            }
        }

        func stop() {
            guard running else { return }
            message = "正在停止，等待确认…"
            session?.stop()
            session = nil
        }

        func start() {
            guard installed, canStart, !running, service.status == .enabled, let driver = try? FanLauncher() else { return }
            revision += 1
            session = driver
            running = true
            message = "正在检查控制权…"
            Task { [low, high] in
                let result = await Task.detached(priority: .utility) { [self] in
                    let confirmed = driver.run(low: low, high: high) { sample in
                        Task { @MainActor in
                            guard session === driver else { return }
                            readout = String(format: "%.1f °C   %.0f RPM", sample.mean, sample.rpm)
                            message = String(format: "硬件目标 %.0f RPM · 最多 60 秒", sample.target)
                        }
                    }
                    var sample = Self.read()
                    if !confirmed {
                        for _ in 0 ..< 12 where sample?.mode != 0 {
                            try? await Task.sleep(for: .milliseconds(250))
                            sample = Self.read()
                        }
                    }
                    return (sample, confirmed)
                }.value
                session = nil
                finished(result.0, confirmed: result.1)
            }
        }

        func finished(_ sample: FanSample?, confirmed: Bool) {
            running = false
            if apply(sample) {
                message = confirmed ? "已交还系统自动控制。" : "会话取消或中断，已读回系统自动模式。"
            } else {
                canStart = false
                message = "未确认自动模式，请立即检查并恢复原风扇工具。"
            }
        }
    }
#endif
