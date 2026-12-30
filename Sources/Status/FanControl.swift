#if FAN_LAB
    import AppKit
    import Combine
    import FanLink
    import ServiceManagement

    enum FanMode: String, Codable, CaseIterable {
        case system, temperature, fixed

        var icon: String {
            switch self {
            case .system: "desktopcomputer"
            case .temperature: "thermometer.medium"
            case .fixed: "fan"
            }
        }

        var title: String {
            switch self {
            case .system: "系统自动"
            case .temperature: "温度调速"
            case .fixed: "固定转速"
            }
        }
    }

    struct FanPlan: Codable, Equatable {
        private static let key = "status.fan.plan.v1"
        var mode = FanMode.system
        var low = 49
        var high = 90
        var rpm = 1800
        var lastMode: FanMode?

        var valid: Bool {
            (40 ... 55).contains(low) && [75, 83, 90].contains(high) && (1350 ... 2500).contains(rpm)
        }

        static func load(_ defaults: UserDefaults) -> Self {
            guard let data = defaults.data(forKey: key),
                  var plan = try? JSONDecoder().decode(Self.self, from: data), plan.valid else { return Self() }
            // Migrate the two discontinued presets to the validated gentle curve.
            plan.high = 90
            return plan
        }

        func save(_ defaults: UserDefaults) {
            defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
        }
    }

    /// Reuse a single read-only connection between ticks. No polling while the service supplies samples.
    private actor FanTelemetry {
        private var reader: FanReader?

        func sample() -> FanSample? {
            do {
                if reader == nil { reader = try FanReader(SMC()) }
                return try reader?.sample()
            } catch {
                reader = nil
                return nil
            }
        }

        func reset() {
            reader = nil
        }
    }

    @MainActor
    final class FanLabModel: ObservableObject {
        static let shared = FanLabModel(defaults: .standard)
        @Published var draft: FanPlan
        @Published private(set) var selected: FanPlan
        @Published private(set) var reading = FanReading.unavailable
        @Published private(set) var target: Int?
        @Published private(set) var message = ""
        @Published private(set) var running = false
        @Published private(set) var canStart = false
        @Published private(set) var stopping = false
        @Published private var status = SMAppService.Status.notRegistered
        private let defaults: UserDefaults?
        private let service = SMAppService.daemon(plistName: FanIdentity.helper + ".plist")
        private let telemetry = FanTelemetry()
        private var session: FanLauncher?
        private var revision = 0
        private var suspended = false
        private var sampling = false
        private var fault: String?
        private var external = false
        @Published private var awaitingApproval: FanPlan?
        private var pendingEdit: Task<Void, Never>?
        let installed: Bool = {
            let app = Bundle.main.bundleURL
            guard app.deletingLastPathComponent().path == "/Applications",
                  Bundle.main.bundleIdentifier == FanIdentity.app else { return false }
            return ["FanProbe", "FanWatch"].allSatisfy { name in
                let path = app.appendingPathComponent("Contents/MacOS/\(name)").path
                return (try? protectedHelper(at: path, name: name)) != nil
            }
        }()

        init(defaults: UserDefaults? = nil) {
            self.defaults = FanIdentity.sessionSeconds == nil ? defaults : nil
            let plan = self.defaults.map(FanPlan.load) ?? FanPlan()
            selected = plan
            draft = plan
        }

        var pending: Bool {
            status == .requiresApproval
        }

        var enabled: Bool {
            installed && status == .enabled
        }

        var serviceAction: String {
            status == .enabled || pending ? "移除服务" : "启用服务"
        }

        var notice: String {
            if pending { return "等待批准后台服务" }
            if !controlOn, selected.mode == .system, reading.mean != nil, !external, fault == nil { return "" }
            return fault ?? message
        }

        var activeTitle: String {
            if stopping { return "正在交还" }
            if running { return target == nil ? "正在连接" : selected.mode.title }
            if awaitingApproval != nil { return "等待批准" }
            if external { return "其他工具控制" }
            if reading.mean == nil { return "暂无读数" }
            return "系统自动"
        }

        var controlOn: Bool {
            awaitingApproval != nil || (selected.mode != .system && (running || (enabled && fault == nil)))
        }

        var preferredMode: FanMode {
            if draft.mode != .system { return draft.mode }
            return draft.lastMode == .fixed ? .fixed : .temperature
        }

        var canApply: Bool {
            !stopping && (controlOn || (!external && draft.valid))
        }

        func setControl(_ active: Bool) {
            pendingEdit?.cancel()
            guard !stopping else { return }
            if active {
                guard !external, draft.valid else { return }
                draft.mode = preferredMode
                request()
            } else {
                awaitingApproval = nil
                fault = nil
                selectSystem()
                revision += 1
                stop()
            }
        }

        /// Coalesce slider/stepper events. Never let a delayed edit re-arm a stopped session.
        func edit(_ change: (inout FanPlan) -> Void) {
            var next = draft
            change(&next)
            guard !stopping, next.valid, next != draft else { return }
            draft = next
            pendingEdit?.cancel()
            let wasOn = controlOn
            if awaitingApproval != nil {
                awaitingApproval = next
                return
            }
            pendingEdit = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                guard let self, !suspended, !stopping, wasOn == controlOn, selected != draft else { return }
                if wasOn {
                    request()
                } else if selected.mode == .system {
                    selectSystem()
                }
            }
        }

        func syncService(_ current: SMAppService.Status) {
            revision += 1
            status = current
        }

        func refreshIfChanged() {
            guard !running, status != service.status else { return }
            refresh()
        }

        func refresh() {
            guard !running else { return }
            syncService(service.status)
            if let plan = awaitingApproval, enabled {
                awaitingApproval = nil
                if plan == draft {
                    request()
                    return
                }
            }
            Task { await tick() }
        }

        func configure() {
            guard !running else { return }
            guard installed else {
                fault = "请从应用程序文件夹打开已安装的 Status。"
                return
            }
            let removing = service.status == .enabled || service.status == .requiresApproval
            do {
                if removing {
                    awaitingApproval = nil
                    selectSystem()
                    try service.unregister()
                } else {
                    try service.register()
                }
                fault = nil
            } catch {
                fault = "服务设置失败，请检查系统登录项。"
            }
            syncService(service.status)
            if !removing, enabled || pending { fault = nil }
        }

        private func selectSystem() {
            pendingEdit?.cancel()
            let previous = preferredMode
            draft.mode = .system
            draft.lastMode = previous
            selected = draft
            if let defaults { selected.save(defaults) }
        }

        private func request() {
            guard !stopping, draft.valid else { return }
            fault = nil
            awaitingApproval = nil
            if draft.mode != .system {
                syncService(service.status)
                if !enabled, !pending { configure() }
                if pending {
                    awaitingApproval = draft
                    SMAppService.openSystemSettingsLoginItems()
                    return
                }
                guard enabled else { return }
            }
            draft.lastMode = nil
            selected = draft
            if let defaults { selected.save(defaults) }
            if running { stop() } else { refresh() }
        }

        @discardableResult
        func apply(_ sample: FanSample?) -> Bool {
            let ready = sample?.canStart == true
            if canStart != ready { canStart = ready }
            external = sample?.mode == 1
            guard let sample else {
                reading = .unavailable
                message = "暂时无法读取风扇数据。"
                return false
            }
            show(mean: sample.mean, rpm: sample.rpm)
            let note = external ? "请先退出其他风扇控制工具。" : ready ? "" : "等待系统转速和温度稳定。"
            if message != note { message = note }
            return sample.mode == 0
        }

        private func show(mean: Float, rpm: Float) {
            let value = FanReading(mean: mean, rpm: rpm)
            if value != reading { reading = value }
        }

        func tick() async {
            guard !suspended, !running, !sampling else { return }
            sampling = true
            defer { sampling = false }
            let token = revision
            let sample = await telemetry.sample()
            guard token == revision, !running, !suspended else { return }
            _ = apply(sample)
            guard selected.mode != .system, fault == nil else { return }
            guard enabled else {
                if !pending { message = "请启用风扇服务。" }
                return
            }
            guard canStart else { return }
            start()
        }

        func suspend() {
            pendingEdit?.cancel()
            suspended = true
            revision += 1
            stop()
            reading = .unavailable
            Task { await telemetry.reset() }
        }

        func wake() {
            suspend()
            suspended = false
            syncService(service.status)
        }

        private func stop() {
            guard running, !stopping else { return }
            stopping = true
            message = "正在交还系统控制…"
            session?.stop()
        }

        private func start() {
            guard enabled, canStart, !running, !suspended, selected.mode != .system else { return }
            guard NSRunningApplication.runningApplications(withBundleIdentifier: "com.crystalidea.macsfancontrol").isEmpty else {
                fault = "请先退出 Macs Fan Control。"
                return
            }
            guard service.status == .enabled, let driver = try? FanLauncher() else {
                syncService(service.status)
                fault = "服务不可用，请重新开启。"
                return
            }
            revision += 1
            session = driver
            running = true
            message = "正在连接风扇服务…"
            let plan = selected
            Task {
                await telemetry.reset()
                let ok = await Task.detached(priority: .utility) { [self] in
                    driver.run(low: plan.low, high: plan.high, fixedRPM: plan.mode == .fixed ? plan.rpm : 0) { [self] sample in
                        guard session === driver, !stopping else { return }
                        show(mean: sample.mean, rpm: sample.rpm)
                        let speed = Int(sample.target.rounded())
                        if speed != target { target = speed }
                        if !message.isEmpty { message = "" }
                    }
                }.value
                var sample = await telemetry.sample()
                if !ok {
                    for _ in 0 ..< 12 where sample?.mode != 0 {
                        try? await Task.sleep(for: .milliseconds(250))
                        sample = await telemetry.sample()
                    }
                }
                session = nil
                finished(sample, confirmed: ok)
            }
        }

        func finished(_ sample: FanSample?, confirmed: Bool) {
            let intentional = stopping
            running = false
            stopping = false
            target = nil
            if intentional, confirmed, sample == nil {
                // A sleeping device may be unavailable even after a verified release.
                reading = .unavailable
                canStart = false
                message = "等待传感器恢复。"
                return
            }
            if !apply(sample) {
                fault = "未确认交还系统，请检查风扇状态。"
                message = fault ?? ""
                canStart = false
                selectSystem()
            } else if !intentional || !confirmed {
                selectSystem()
                message = confirmed && FanIdentity.sessionSeconds != nil ? "已交还系统自动控制。" : "调速中断，已恢复系统自动控制。"
                fault = message
            }
        }
    }
#endif
