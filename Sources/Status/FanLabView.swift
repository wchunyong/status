#if FAN_LAB
    import FanLink
    import ServiceManagement
    import SwiftUI

    struct FanLabView: View {
        @ObservedObject var model: FanLabModel

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 24) {
                    metric("thermometer.medium", "CPU 均温", temperature, .orange)
                    metric("fan.fill", "实际转速", model.reading.speed, .blue)
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        Circle().fill(model.running ? Color.green : .secondary).frame(width: 7, height: 7)
                        Text(model.activeTitle).foregroundStyle(.secondary)
                    }
                    Menu {
                        Button(model.serviceAction) { model.configure() }.disabled(model.running)
                        Button("登录项与扩展…") { SMAppService.openSystemSettingsLoginItems() }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("风扇服务")
                }
                modePicker
                    .disabled(model.stopping)
                VStack(alignment: .leading, spacing: 10) {
                    controls
                }
                .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
                .disabled(model.stopping)
                HStack(spacing: 12) {
                    Text(hint)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button(model.actionTitle) { model.request() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.canApply)
                }
                .frame(minHeight: 36)
            }
            .padding(.horizontal, 24)
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, 22)
        }

        private var modePicker: some View {
            HStack(spacing: 3) {
                ForEach(FanMode.allCases, id: \.self) { mode in
                    let selected = model.draft.mode == mode
                    Button { model.draft.mode = mode } label: {
                        Label(mode.title, systemImage: mode.icon)
                            .fontWeight(selected ? .semibold : .regular)
                            .foregroundStyle(selected ? Color.white : .primary)
                            .frame(maxWidth: .infinity, minHeight: 31)
                            .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(3)
            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        }

        private var temperature: String {
            guard let value = model.reading.mean else { return "— °C" }
            return String(format: "%.1f °C", value)
        }

        private var hint: String {
            if !model.notice.isEmpty { return model.notice }
            if model.running, let target = model.target {
                return "当前目标 \(target) RPM · 退出或休眠时交还系统\n热点达到 70 °C 时优先散热，超过 78 °C 交还系统。"
            }
            if model.draft.mode == .system { return "菜单栏持续显示温度和实际转速。" }
            return "热点达到 70 °C 时优先散热，超过 78 °C 交还系统。"
        }

        private func metric(_ icon: String, _ name: String, _ value: String, _ color: Color) -> some View {
            HStack(spacing: 9) {
                Image(systemName: icon).font(.system(size: 18)).foregroundStyle(color)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.caption).foregroundStyle(.secondary)
                    Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit()
                }
            }
        }

        @ViewBuilder private var controls: some View {
            switch model.draft.mode {
            case .system:
                Label("由 macOS 自动管理散热", systemImage: "desktopcomputer").font(.headline)
                Text("系统根据当前负载调整转速，Status 只读取传感器数据。")
                    .foregroundStyle(.secondary).font(.callout)
            case .temperature:
                HStack {
                    Text("起调温度")
                    Spacer()
                    Stepper("\(model.draft.low) °C", value: $model.draft.low, in: 40 ... 55).monospacedDigit()
                }
                HStack {
                    Text("升速力度")
                    Spacer()
                    Picker("升速力度", selection: $model.draft.high) {
                        Text("柔和").tag(90)
                        Text("均衡").tag(83)
                        Text("强劲").tag(75)
                    }
                    .labelsHidden().pickerStyle(.segmented)
                }
                Text("根据 CPU 均温，在 1350–2500 RPM 之间平滑调节。")
                    .foregroundStyle(.secondary).font(.callout)
            case .fixed:
                HStack {
                    Text("目标转速").font(.headline)
                    Spacer()
                    Text("\(String(model.draft.rpm)) RPM").monospacedDigit().fontWeight(.semibold)
                    Stepper("调整转速", value: $model.draft.rpm, in: 1350 ... 2500, step: 50).labelsHidden()
                }
                HStack {
                    Text("1350")
                    Slider(value: Binding(get: { Double(model.draft.rpm) },
                                          set: { model.draft.rpm = Int(($0 / 50).rounded()) * 50 }),
                           in: 1350 ... 2500).accessibilityLabel("目标转速")
                    Text("2500")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }
#endif
