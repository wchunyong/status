import AppKit
import CoreText
import StatusCore

struct FanReading: Codable, Equatable {
    static let unavailable = FanReading(mean: nil, rpm: nil)
    let mean: Float?
    let rpm: Float?

    var temperature: String {
        guard let mean, (5 ... 120).contains(mean) else { return "—°C" }
        return "\(Int(mean.rounded()))°C"
    }

    var speed: String {
        guard let rpm, (0 ... 6000).contains(rpm) else { return "— RPM" }
        return "\(Int(rpm.rounded())) RPM"
    }
}

/// 仅保留菜单栏可见的数据。逐核、明细和未显示的小数变化不触发重绘。
struct StatusBarItemContent: Equatable {
    struct Column: Equatable {
        let top: String
        let bottom: String
        let width: CGFloat
        let isNetwork: Bool
        var isFan = false
    }

    let columns: [Column]
    let compact: Bool

    init(sample: Sample?, settings: StatusSettings, fan: FanReading? = nil) {
        let small = settings.compactMode
        compact = small
        let percentWidth: CGFloat = small ? 26 : 30
        columns = settings.visibleItems(includingFan: fan != nil).map { item in
            switch item {
            case .network:
                let formatter = StatusBarByteRateFormatter(unit: settings.networkUnit)
                let up = formatter.format(bytesPerSecond: sample?.networkRate.bytesPerSecondOut ?? 0)
                let down = formatter.format(bytesPerSecond: sample?.networkRate.bytesPerSecondIn ?? 0)
                let arrows = settings.showNetworkArrows
                // 按常用读数给网速和百分比列留同样的左右余量，关闭箭头时收回占位。
                let bits = settings.networkUnit == .kbps || settings.networkUnit == .mbps
                let rateWidth: CGFloat = small ? (bits ? 35 : 32) : (bits ? 40 : 36)
                let width = rateWidth + (arrows ? 12 : 0)
                return Column(top: arrows ? "↑ " + up : up.trimmingCharacters(in: .whitespaces),
                              bottom: arrows ? "↓ " + down : down.trimmingCharacters(in: .whitespaces),
                              width: width, isNetwork: true)
            case .memory:
                let formatter = MemoryDisplayFormatter(format: settings.memoryFormat, unit: settings.memoryUnit)
                let width: CGFloat
                switch settings.memoryFormat {
                case .percent: width = percentWidth
                case .usedOnly: width = settings.memoryUnit == .mb ? (small ? 48 : 58) : (small ? 36 : 44)
                case .usedOfTotal: width = settings.memoryUnit == .mb ? (small ? 72 : 84) : (small ? 40 : 48)
                }
                return Column(top: formatter.string(for: sample?.memory ?? .zero),
                              bottom: "MEM", width: width, isNetwork: false)
            case .cpu:
                return Column(top: PercentFormatter().format(fraction: sample?.cpuFraction ?? 0),
                              bottom: "CPU", width: percentWidth, isNetwork: false)
            case .fan:
                let reading = fan ?? .unavailable
                return Column(top: reading.temperature, bottom: reading.speed, width: small ? 41 : 48,
                              isNetwork: false, isFan: true)
            }
        }
    }

    var accessibilityText: String {
        columns.map { column in
            if column.isFan { return "CPU 温度 \(column.top)，风扇 \(column.bottom)" }
            if column.isNetwork { return "上行 \(column.top)，下行 \(column.bottom)" }
            return "\(column.bottom) \(column.top)"
        }.joined(separator: "，")
    }

    private var gap: CGFloat {
        compact ? 5 : 7
    }

    var imageSize: NSSize {
        let width = columns.reduce(0) { $0 + $1.width } + CGFloat(max(0, columns.count - 1)) * gap
        return NSSize(width: max(1, width), height: 20)
    }

    /// CPU、内存和风扇共用上下排样式，网速两行保留同一字号。
    func fonts(for column: Column) -> (top: NSFont, bottom: NSFont) {
        if column.isNetwork {
            let rate = NSFont.monospacedDigitSystemFont(ofSize: compact ? 7.5 : 8.5, weight: .medium)
            return (rate, rate)
        }
        return (.monospacedDigitSystemFont(ofSize: compact ? 8 : 9.5, weight: .semibold),
                .monospacedDigitSystemFont(ofSize: compact ? 6.5 : 7.5, weight: .semibold))
    }

    /// 标准按钮使用黑色透明模板，系统负责高亮和深浅色适配。
    @MainActor
    func image() -> NSImage {
        let size = imageSize
        // AppKit 会为不同菜单栏副本取图。每次内容变化只栅格化一次。
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
            return NSImage(size: size)
        }
        let graphics = context.cgContext
        graphics.scaleBy(x: 2, y: 2)
        graphics.clear(CGRect(origin: .zero, size: size))
        var x: CGFloat = 0
        for column in columns {
            let font = fonts(for: column)
            let top = Row(column.top, font: font.top)
            let bottom = Row(column.bottom, font: font.bottom)
            // 网速两行作为一组居中，使箭头共用左边界。其他指标逐行居中。
            let groupWidth = column.isNetwork ? max(top.width, bottom.width) : nil
            top.draw(in: graphics, at: CGPoint(x: x, y: 14.5), width: column.width, groupWidth: groupWidth)
            bottom.draw(in: graphics, at: CGPoint(x: x, y: 5), width: column.width, groupWidth: groupWidth)
            x += column.width + gap
        }
        bitmap.size = size
        let image = NSImage(size: size)
        image.addRepresentation(bitmap)
        image.isTemplate = true
        return image
    }

    private struct Row {
        let line: CTLine
        let width: CGFloat
        let capHeight: CGFloat

        init(_ string: String, font: NSFont) {
            let text = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: NSColor.black])
            line = CTLineCreateWithAttributedString(text)
            width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            capHeight = font.capHeight
        }

        func draw(in context: CGContext, at point: CGPoint, width available: CGFloat, groupWidth: CGFloat?) {
            let measured = groupWidth ?? width
            let x = point.x + max(0, available - measured) / 2
            let y = ((point.y - capHeight / 2) * 2).rounded() / 2
            context.textMatrix = .identity
            if width > available {
                // 只压缩超宽读数，保留两行字号高度和箭头左边界。
                context.saveGState()
                context.translateBy(x: x, y: y)
                context.scaleBy(x: available / width, y: 1)
                context.textPosition = .zero
            } else {
                context.textPosition = CGPoint(x: x, y: y)
            }
            CTLineDraw(line, context)
            if width > available { context.restoreGState() }
        }
    }
}
