import Foundation

/// 网络速率显示单位。字节单位用 binary（1024），比特单位用 decimal（1000）。
public enum NetworkSpeedUnit: String, CaseIterable, Codable, Sendable {
    case auto // 自动进位 KB/s / MB/s
    case kbps // Kbit/s
    case mbps // Mbit/s
    case kbs // KB/s
    case mbs // MB/s
}

public enum MemoryUnit: String, CaseIterable, Codable, Sendable {
    case autoGB // 自动 GB / MB
    case gb
    case mb
}

public enum MemoryFormat: String, CaseIterable, Codable, Sendable {
    case usedOnly // 12.4 GB
    case usedOfTotal // 12/16G
    case percent // 52%
}

public enum CPUFormat: String, CaseIterable, Codable, Sendable {
    case totalPercent // 38%
}

public enum AppearanceMode: String, CaseIterable, Codable, Sendable {
    case system, light, dark
}

public enum StatusItem: String, CaseIterable, Codable, Sendable {
    case network, memory, cpu, fan
}

/// 全部可配置项（对应 PRD §5.2 设置五 Tab）。Codable + 字段级默认值，
/// 支持旧版本 JSON 缺字段时回退默认（前向兼容）。
public struct StatusSettings: Codable, Equatable, Sendable {
    public var refreshIntervalSeconds: Double = 1.0
    public var networkUnit: NetworkSpeedUnit = .auto
    public var showNetworkArrows: Bool = true
    public var memoryUnit: MemoryUnit = .autoGB
    public var memoryFormat: MemoryFormat = .usedOfTotal
    public var cpuFormat: CPUFormat = .totalPercent
    public var showCPUPerCore: Bool = false
    public var itemOrder: [StatusItem] = [.network, .memory, .cpu]
    public var hiddenItems: Set<StatusItem> = []
    // Keep the v1 arrays readable when rolling back to a three-column build.
    private var fanPosition: Int?
    private var fanHidden: Bool?
    public var compactMode: Bool = false
    public var launchAtLogin: Bool = false
    public var appearance: AppearanceMode = .system
    public var screenAlwaysOn: Bool = false // 屏幕常亮

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case refreshIntervalSeconds, networkUnit, showNetworkArrows
        case memoryUnit, memoryFormat, cpuFormat, showCPUPerCore
        case itemOrder, hiddenItems, fanPosition, fanHidden, compactMode, launchAtLogin, appearance
        case screenAlwaysOn
    }

    public init(from decoder: Decoder) throws {
        self = StatusSettings() // 先取全部默认值
        let c = try decoder.container(keyedBy: CodingKeys.self)
        refreshIntervalSeconds = try c.decodeIfPresent(Double.self, forKey: .refreshIntervalSeconds) ?? refreshIntervalSeconds
        networkUnit = try c.decodeIfPresent(NetworkSpeedUnit.self, forKey: .networkUnit) ?? networkUnit
        showNetworkArrows = try c.decodeIfPresent(Bool.self, forKey: .showNetworkArrows) ?? showNetworkArrows
        memoryUnit = try c.decodeIfPresent(MemoryUnit.self, forKey: .memoryUnit) ?? memoryUnit
        memoryFormat = try c.decodeIfPresent(MemoryFormat.self, forKey: .memoryFormat) ?? memoryFormat
        cpuFormat = try c.decodeIfPresent(CPUFormat.self, forKey: .cpuFormat) ?? cpuFormat
        showCPUPerCore = try c.decodeIfPresent(Bool.self, forKey: .showCPUPerCore) ?? showCPUPerCore
        itemOrder = try c.decodeIfPresent([StatusItem].self, forKey: .itemOrder) ?? itemOrder
        itemOrder = Self.normalizedItemOrder(itemOrder)
        hiddenItems = try c.decodeIfPresent(Set<StatusItem>.self, forKey: .hiddenItems) ?? hiddenItems
        hiddenItems.remove(.fan)
        fanPosition = try c.decodeIfPresent(Int.self, forKey: .fanPosition)
        fanHidden = try c.decodeIfPresent(Bool.self, forKey: .fanHidden)
        compactMode = try c.decodeIfPresent(Bool.self, forKey: .compactMode) ?? compactMode
        if itemOrder.allSatisfy(hiddenItems.contains), fanHidden != false, let first = itemOrder.first {
            hiddenItems.remove(first)
        }
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? launchAtLogin
        appearance = try c.decodeIfPresent(AppearanceMode.self, forKey: .appearance) ?? appearance
        screenAlwaysOn = try c.decodeIfPresent(Bool.self, forKey: .screenAlwaysOn) ?? screenAlwaysOn
    }

    public func menuOrder(includingFan: Bool) -> [StatusItem] {
        guard includingFan else { return itemOrder }
        var items = itemOrder
        items.insert(.fan, at: min(items.count, max(0, fanPosition ?? items.count)))
        return items
    }

    public mutating func move(_ item: StatusItem, by delta: Int, includingFan: Bool) {
        var items = menuOrder(includingFan: includingFan)
        guard delta == -1 || delta == 1, let index = items.firstIndex(of: item),
              items.indices.contains(index + delta) else { return }
        items.swapAt(index, index + delta)
        if includingFan { fanPosition = items.firstIndex(of: .fan) }
        itemOrder = items.filter { $0 != .fan }
    }

    public var visibleItems: [StatusItem] {
        visibleItems(includingFan: false)
    }

    public func visibleItems(includingFan: Bool) -> [StatusItem] {
        let items = menuOrder(includingFan: includingFan).filter(isVisible)
        return items.isEmpty ? [itemOrder.first ?? .network] : items
    }

    public mutating func setVisible(_ visible: Bool, item: StatusItem, includingFan: Bool = false) {
        guard visible || visibleItems(includingFan: includingFan).count > 1 else { return }
        if item == .fan {
            fanHidden = !visible
        } else if visible {
            hiddenItems.remove(item)
        } else {
            hiddenItems.insert(item)
            if includingFan, itemOrder.allSatisfy(hiddenItems.contains) { fanHidden = false }
        }
    }

    public func isVisible(_ item: StatusItem) -> Bool {
        item == .fan ? fanHidden != true : !hiddenItems.contains(item)
    }

    private static func normalizedItemOrder(_ decoded: [StatusItem]) -> [StatusItem] {
        var result: [StatusItem] = []
        for item in decoded where item != .fan && !result.contains(item) {
            result.append(item)
        }
        for item in StatusSettings().itemOrder where !result.contains(item) {
            result.append(item)
        }
        return result
    }
}

/// 设置持久化（UserDefaults JSON blob）。UserDefaults 自身线程安全，故 @unchecked Sendable。
public final class SettingsStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "status.settings.v1") {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> StatusSettings {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(StatusSettings.self, from: data)
        else {
            return StatusSettings()
        }
        return decoded
    }

    public func save(_ settings: StatusSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: key)
    }

    public func clear() {
        defaults.removeObject(forKey: key)
    }
}
