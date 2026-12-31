import AppKit
@testable import Status
import StatusCore
import XCTest

final class MenuSpacingTests: XCTestCase {
    private func content(_ settings: StatusSettings, rate: Double = 6, cpu: Double = 0.12,
                         fan: FanReading? = nil) -> StatusBarItemContent
    {
        let memory = MemoryStats(pageSize: 4096, freePages: 28, activePages: 0, inactivePages: 0,
                                 wiredPages: 0, compressedPages: 0, internalPages: 0, totalBytes: 409_600)
        let sample = Sample(cpuFraction: cpu, memory: memory,
                            networkRate: NetworkRate(bytesPerSecondIn: 9216, bytesPerSecondOut: rate * 1024))
        return StatusBarItemContent(sample: sample, settings: settings, fan: fan)
    }

    /// 从两行实际着墨的像素计算相邻指标空隙，捕获列内多余留白。
    @MainActor
    private func gaps(_ content: StatusBarItemContent) throws -> [CGFloat] {
        let bitmap = try XCTUnwrap(content.image().representations.first as? NSBitmapImageRep)
        var last: Int?
        var spaces: [Int] = []
        for x in 0 ..< bitmap.pixelsWide {
            guard (0 ..< bitmap.pixelsHigh).contains(where: { (bitmap.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.1 })
            else { continue }
            if let last, x - last > 1 { spaces.append(x - last - 1) }
            last = x
        }
        return spaces.sorted(by: >).prefix(content.columns.count - 1).map { CGFloat($0) / 2 }
    }

    @MainActor
    func testFanColumnGaps() throws {
        var settings = StatusSettings()
        settings.memoryFormat = .percent
        settings.itemOrder = [.network, .cpu, .memory]
        for compact in [false, true] {
            settings.compactMode = compact
            let bar = content(settings, fan: FanReading(mean: 52.3, rpm: 1001))
            let distances = try gaps(bar)
            print("Fan gaps (pt):", distances)
            XCTAssertEqual(distances.count, 3)
            XCTAssertEqual(distances.first ?? 0, distances.last ?? 0, accuracy: 1.5)
            XCTAssertTrue(distances.allSatisfy { (compact ? 9 ... 14 : 13 ... 17).contains($0) })
        }
    }

    @MainActor
    func testScreenshotGapsAreBalanced() throws {
        var settings = StatusSettings()
        settings.memoryFormat = .percent
        settings.itemOrder = [.network, .cpu, .memory]
        let bar = content(settings)
        let distances = try gaps(bar)
        print("Screenshot gaps (pt):", distances)
        let rep = try XCTUnwrap(bar.image().representations.first as? NSBitmapImageRep)
        let snapshot = try XCTAttachment(data: XCTUnwrap(rep.representation(using: .png, properties: [:])),
                                         uniformTypeIdentifier: "public.png")
        snapshot.name = "Spacing"
        snapshot.lifetime = .keepAlways
        add(snapshot)
        XCTAssertEqual(distances.count, 2)
        XCTAssertEqual(distances.first ?? 0, distances.last ?? 0, accuracy: 1)
        XCTAssertTrue(distances.allSatisfy { (13 ... 17).contains($0) })
        XCTAssertLessThanOrEqual(bar.imageSize.width, 128)
    }

    @MainActor
    func testSpacingAfterReorderingAndHidingArrows() throws {
        var settings = StatusSettings()
        settings.memoryFormat = .percent
        for compact in [false, true] {
            settings.compactMode = compact
            for arrows in [false, true] {
                settings.showNetworkArrows = arrows
                for index in 0 ... 2 {
                    settings.itemOrder = [.cpu, .memory]
                    settings.itemOrder.insert(.network, at: index)
                    let bar = content(settings)
                    let distances = try gaps(bar)
                    XCTAssertEqual(distances.count, 2)
                    XCTAssertEqual(distances.first ?? 0, distances.last ?? 0, accuracy: 1.5, "\(settings.itemOrder) \(distances)")
                    XCTAssertTrue(distances.allSatisfy { (compact ? 9 ... 14 : 13 ... 17).contains($0) })
                    let fast = content(settings, rate: 999, cpu: 1)
                    XCTAssertEqual(bar.imageSize, fast.imageSize)
                    XCTAssertGreaterThanOrEqual(try gaps(fast).min() ?? 0, compact ? 5 : 7, "index=\(index), arrows=\(arrows)")
                }
            }
        }
    }
}

extension MenuSpacingTests {
    @MainActor
    func testAllColumnsUseSameFontAndFitCommonReadings() {
        for compact in [false, true] {
            var settings = StatusSettings()
            settings.compactMode = compact
            settings.memoryFormat = .percent
            let bar = content(settings, cpu: 1, fan: FanReading(mean: 52, rpm: 6000))
            XCTAssertEqual(bar.columns.count, 4)
            let expected = NSFont.monospacedDigitSystemFont(ofSize: compact ? 7.5 : 8.5, weight: .semibold)
            XCTAssertEqual(bar.font, expected)
            for column in bar.columns {
                for text in [column.top, column.bottom] {
                    let width = (text as NSString).size(withAttributes: [.font: bar.font]).width
                    XCTAssertLessThanOrEqual(width, column.width, text)
                }
            }
        }
    }

    @MainActor
    func testFanBetweenNetworkAndCPU() throws {
        var settings = StatusSettings()
        settings.memoryFormat = .percent
        settings.itemOrder = [.network, .cpu, .memory]
        settings.move(.fan, by: -1, includingFan: true)
        settings.move(.fan, by: -1, includingFan: true)
        for compact in [false, true] {
            settings.compactMode = compact
            let bar = content(settings, fan: FanReading(mean: 52, rpm: 1001))
            XCTAssertTrue(bar.columns[1].isFan)
            let distances = try gaps(bar)
            print("Middle fan gaps (pt):", distances)
            XCTAssertEqual(distances.count, 3)
            XCTAssertEqual(distances.first ?? 0, distances.last ?? 0, accuracy: 1)
            let slower = content(settings, cpu: 0.08, fan: FanReading(mean: 48, rpm: 949))
            XCTAssertEqual(bar.columns.map(\.width), slower.columns.map(\.width))
            XCTAssertLessThanOrEqual(bar.imageSize.width, compact ? 152 : 177)
        }
    }
}
