enum Curve {
    /// 实验参照当前用户曲线。输出只用于对照，不接管长期调速。
    static func target(sensors: [Float], minimum: Float, maximum: Float) -> Float? {
        guard !sensors.isEmpty, sensors.allSatisfy({ (5 ... 120).contains($0) }),
              minimum.isFinite, maximum.isFinite, minimum > 0, maximum > minimum else { return nil }
        let temperature = sensors.reduce(0, +) / Float(sensors.count)
        let fraction = min(1, max(0, (temperature - 49) / (90 - 49)))
        return (minimum + fraction * (maximum - minimum)).rounded()
    }

    static func verified(actual: Float, target: Float, requested: Float) -> Bool {
        abs(actual - requested) <= 60 && abs(target - requested) <= 5
    }
}
