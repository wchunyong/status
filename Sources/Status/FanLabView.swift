#if FAN_LAB
    import FanLink
    import SwiftUI

    struct FanLabView: View {
        @StateObject var model: FanLabModel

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
                    Stepper("上限温度  \(model.high) °C", value: $model.high, in: 75 ... 90)
                }
                .disabled(model.running)
                Text("目标限制在 1350–2500 RPM。切换页面、关闭设置或休眠会结束本次控制。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                HStack {
                    Text(model.message).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(model.running ? "交还系统" : "授权运行 60 秒") {
                        if model.running { model.stop() } else { model.start() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.running && !model.canStart)
                }
            }
            .padding(28)
            .onAppear { model.refresh() }
            .onDisappear { model.stop() }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
                model.stop()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
                if (note.object as? NSWindow)?.delegate is SettingsWindowController { model.stop() }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                model.stop()
            }
        }
    }

    @MainActor
    final class FanLabModel: ObservableObject {
        @Published var low = 49
        @Published var high = 90
        @Published var readout = "—"
        @Published var message = "请先退出其他风扇控制工具。"
        @Published private(set) var running = false
        @Published private(set) var canStart = false
        private var listener: FanLink?
        private var connection: FanLink?
        private var revision = 0

        @discardableResult
        func apply(_ row: String) -> Bool {
            canStart = false
            let fields = row.split(separator: ",", omittingEmptySubsequences: false)
            let data = fields.compactMap { Float($0) }
            guard fields.count == 7, data.count == 7, data.allSatisfy(\.isFinite) else {
                readout = "—"
                message = "无法读取风扇，已停用控制。"
                return false
            }
            readout = String(format: "%.1f °C   %.0f RPM", data[4], data[2])
            canStart = data[1] == 0 && (900 ... 1150).contains(data[2]) &&
                (999 ... 1150).contains(data[3]) && (5 ... 75).contains(data[5])
            message = canStart ? "当前由系统控制。请保持其他风扇工具关闭。" : "请退出其他风扇工具，待系统低速运行后刷新。"
            return data[1] == 0
        }

        func refresh() {
            guard !running, let tool = FanLauncher.bundled else { return }
            revision += 1
            let token = revision
            canStart = false
            Task {
                let row = await Task.detached(priority: .utility) { tool.read() }.value
                if revision == token { apply(row) }
            }
        }

        func stop() {
            guard running else { return }
            message = "正在停止，等待确认…"
            connection?.stop()
            listener?.stop()
            listener = nil
        }

        func start() {
            let id = UUID()
            guard canStart, !running, let tool = FanLauncher.bundled, let server = try? FanLink(listen: id) else { return }
            revision += 1
            listener = server
            running = true
            canStart = false
            message = "等待本次实验授权…"
            let thresholds = (low, high)
            Task.detached(priority: .utility) { [weak self] in
                guard let peer = try? server.acceptClient() else { return }
                defer { peer.stop() }
                while let sample = try? peer.receiveSample() {
                    guard await self?.update(server, peer, sample) == true else { break }
                }
            }
            Task {
                let result = await Task.detached(priority: .utility) { tool.launch(id, thresholds) }.value
                server.stop()
                connection?.stop()
                connection = nil
                listener = nil
                let row = await Task.detached(priority: .utility) { tool.read() }.value
                finished(row, confirmed: result)
            }
        }

        func finished(_ row: String, confirmed: Bool) {
            running = false
            if apply(row) {
                message = confirmed ? "已交还系统自动控制。" : "会话取消或中断，已读回系统自动模式。"
            } else {
                canStart = false
                message = "未确认自动模式，请立即检查并恢复原风扇工具。"
            }
        }

        private func update(_ server: FanLink, _ peer: FanLink, _ sample: FanSnapshot) -> Bool {
            guard server === listener, (try? peer.renew()) != nil else { return false }
            connection = peer
            readout = String(format: "%.1f °C   %.0f RPM", sample.mean, sample.rpm)
            message = String(format: "硬件目标 %.0f RPM · 会话最多 60 秒", sample.target)
            return true
        }
    }
#endif
