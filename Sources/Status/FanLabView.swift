#if FAN_LAB
    import FanLink
    import ServiceManagement
    import SwiftUI

    struct FanLabView: View {
        @ObservedObject var model: FanLabModel

        var body: some View {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 28) {
                    metric("thermometer.medium", "CPU 均温", temperature, .orange)
                    metric("fan.fill", "实际转速", model.reading.speed, .blue)
                    Spacer(minLength: 0)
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
                VStack(spacing: 12) {
                    HStack(spacing: 10) {
                        Text("风扇控制").font(.headline)
                        Spacer()
                        Text(status).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                        Toggle("风扇控制", isOn: Binding(get: { model.controlOn }, set: { model.setControl($0) }))
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .disabled(!model.canApply)
                    }
                    Divider()
                    modePicker
                    controls
                }
                .padding(16)
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                .disabled(model.stopping)
                if !model.notice.isEmpty {
                    HStack {
                        Text(model.notice).font(.callout).foregroundStyle(.secondary)
                        if model.pending {
                            Button("前往批准") { SMAppService.openSystemSettingsLoginItems() }
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, 22)
        }

        private var status: String {
            if model.stopping { return model.activeTitle }
            if let target = model.target { return "目标 \(target) RPM" }
            if let limit = FanIdentity.sessionSeconds { return "限时 \(limit) 秒" }
            return model.activeTitle
        }

        private var modePicker: some View {
            HStack(spacing: 3) {
                ForEach([FanMode.temperature, .fixed], id: \.self) { mode in
                    let selected = model.preferredMode == mode
                    Button { model.edit { $0.mode = mode } } label: {
                        Label(mode.title, systemImage: mode.icon)
                            .fontWeight(selected ? .semibold : .regular)
                            .foregroundStyle(selected ? Color.white : .primary)
                            .frame(maxWidth: .infinity, minHeight: 29)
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

        private func metric(_ icon: String, _ name: String, _ value: String, _ color: Color) -> some View {
            HStack(spacing: 9) {
                Image(systemName: icon).font(.system(size: 18)).foregroundStyle(color)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.caption).foregroundStyle(.secondary)
                    Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit()
                }
            }
        }

        private var controls: some View {
            let fixed = model.preferredMode == .fixed
            let name = fixed ? "目标转速" : "起调温度"
            let limits = fixed ? 1350 ... 2500 : 40 ... 55
            let step = fixed ? 50 : 1
            let value = Binding<Int>(
                get: { fixed ? model.draft.rpm : model.draft.low },
                set: { next in
                    model.edit {
                        if fixed { $0.rpm = next } else { $0.low = next }
                    }
                }
            )
            return HStack(spacing: 12) {
                Text(name)
                Slider(value: Binding(
                    get: { Double(value.wrappedValue) },
                    set: { value.wrappedValue = Int(($0 / Double(step)).rounded()) * step }
                ), in: Double(limits.lowerBound) ... Double(limits.upperBound))
                    .accessibilityLabel(name)
                Text(String(value.wrappedValue) + (fixed ? " RPM" : " °C"))
                    .monospacedDigit().frame(width: 72, alignment: .trailing)
                Stepper(name, value: value, in: limits, step: step).labelsHidden()
            }
        }
    }
#endif
