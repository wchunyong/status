import ServiceManagement
import StatusCore
import SwiftUI

/// 主设置界面（PRD §5.2）。绑定 SettingsModel，改动经 `SettingsModel` 的
/// `$value` 订阅自动 `persist()` 落盘并实时生效（持久化是 SettingsModel 的不变式）。
struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    enum Page: String, CaseIterable {
        case general = "通用"
        case network = "网络"
        case memory = "内存"
        case cpu = "CPU"
        #if FAN_LAB
            case fan = "风扇"
        #endif
        case display = "显示"
    }

    @State private var page: Page

    init(model: SettingsModel, page: Page = .general) {
        self.model = model
        _page = State(initialValue: page)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(Page.allCases, id: \.self) { item in
                    Button {
                        page = item
                    } label: {
                        Text(item.rawValue)
                            .fontWeight(page == item ? .semibold : .regular)
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .contentShape(Rectangle())
                            .background(.primary.opacity(page == item ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(page == item ? .isSelected : [])
                }
            }
            .padding(3)
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
            .padding(.horizontal, 24)
            .padding(.top, 18)
            switch page {
            case .general: general
            case .network: network
            case .memory: memory
            case .cpu: cpuTab
            case .display: display
            #if FAN_LAB
                case .fan: FanLabView(model: .shared).onAppear { FanLabModel.shared.refresh() }
            #endif
            }
        }
        .frame(width: 500, height: 380)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { model.refreshLoginItem() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshLoginItem()
            #if FAN_LAB
                if page == .fan { FanLabModel.shared.refreshIfChanged() }
            #endif
        }
    }

    // MARK: 通用

    private var general: some View {
        Form {
            Picker("刷新间隔", selection: $model.value.refreshIntervalSeconds) {
                Text("1 秒").tag(1.0)
                Text("2 秒").tag(2.0)
                Text("5 秒").tag(5.0)
            }
            Picker("外观", selection: $model.value.appearance) {
                Text("跟随系统").tag(AppearanceMode.system)
                Text("浅色").tag(AppearanceMode.light)
                Text("深色").tag(AppearanceMode.dark)
            }
            Toggle("开机自启动", isOn: Binding(
                get: { model.canManageLoginItem && model.value.launchAtLogin },
                set: { model.setLaunchAtLogin($0) }
            ))
            .disabled(!model.canManageLoginItem)
            if let message = model.loginItemMessage {
                VStack(alignment: .leading, spacing: 4) {
                    Text(message).font(.callout)
                    Button("打开登录项设置") { SMAppService.openSystemSettingsLoginItems() }
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    // MARK: 网络

    private var network: some View {
        Form {
            Picker("速率单位", selection: $model.value.networkUnit) {
                Text("自动").tag(NetworkSpeedUnit.auto)
                Text("KB/s").tag(NetworkSpeedUnit.kbs)
                Text("MB/s").tag(NetworkSpeedUnit.mbs)
                Text("Kbps").tag(NetworkSpeedUnit.kbps)
                Text("Mbps").tag(NetworkSpeedUnit.mbps)
            }
            Toggle("显示方向箭头（↓↑）", isOn: $model.value.showNetworkArrows)
        }
        .formStyle(.grouped)
        .padding()
    }

    // MARK: 内存

    private var memory: some View {
        Form {
            Picker("显示单位", selection: $model.value.memoryUnit) {
                Text("自动 GB/MB").tag(MemoryUnit.autoGB)
                Text("GB").tag(MemoryUnit.gb)
                Text("MB").tag(MemoryUnit.mb)
            }
            Picker("显示格式", selection: $model.value.memoryFormat) {
                Text("仅已用").tag(MemoryFormat.usedOnly)
                Text("已用 / 总量").tag(MemoryFormat.usedOfTotal)
                Text("百分比").tag(MemoryFormat.percent)
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    // MARK: CPU

    private var cpuTab: some View {
        Form {
            Toggle("显示单核占用（详情浮窗）", isOn: $model.value.showCPUPerCore)
        }
        .formStyle(.grouped)
        .padding()
    }

    // MARK: 显示

    #if FAN_LOCAL_STATUS
        private let includesFan = true
    #else
        private let includesFan = false
    #endif

    private var display: some View {
        let order = model.value.menuOrder(includingFan: includesFan)
        let visible = model.value.visibleItems(includingFan: includesFan)
        return Form {
            Section("菜单栏顺序与显隐") {
                ForEach(order, id: \.self) { item in
                    HStack {
                        Toggle(item.title, isOn: Binding(
                            get: { visible.contains(item) },
                            set: { model.value.setVisible($0, item: item, includingFan: includesFan) }
                        ))
                        .disabled(visible == [item])
                        Spacer()
                        moveButton(item, up: true).disabled(item == order.first)
                        moveButton(item, up: false).disabled(item == order.last)
                    }
                }
            }
            Toggle("紧凑模式", isOn: $model.value.compactMode)
        }
        .formStyle(.grouped)
        .padding(.horizontal)
    }

    private func moveButton(_ item: StatusItem, up: Bool) -> some View {
        Button {
            model.value.move(item, by: up ? -1 : 1, includingFan: includesFan)
        } label: {
            Image(systemName: up ? "chevron.up" : "chevron.down").frame(width: 14)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel((up ? "上移" : "下移") + item.title)
    }
}

private extension StatusItem {
    var title: String {
        switch self {
        case .network: "网络"
        case .memory: "内存"
        case .cpu: "CPU"
        case .fan: "风扇"
        }
    }
}
