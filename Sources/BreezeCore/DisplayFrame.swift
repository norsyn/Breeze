import Foundation

public struct DisplayFrame {
    public let time: Date
    public let levels: [Component: Double]
    public let speeds: [Double?]
    public init(_ sample: Snapshot) {
        time = sample.time
        levels = sample.temperatures
        speeds = sample.fans.map(\.actual)
    }
    public func speed(_ i: Int) -> Double? { speeds.indices.contains(i) ? speeds[i] : nil }

    private init(time: Date, levels: [Component: Double], speeds: [Double?]) {
        self.time = time
        self.levels = levels
        self.speeds = speeds
    }

    public static let delay: TimeInterval = 2

    // Only the displayed endpoint is synthetic. Never extrapolate late samples.
    public static func playback(_ samples: [DisplayFrame], at now: Date) -> [DisplayFrame] {
        let time = now.addingTimeInterval(-delay)
        guard let i = samples.lastIndex(where: { $0.time <= time }) else {
            return Array(samples.prefix(1))
        }
        guard i + 1 < samples.count else { return samples }
        let a = samples[i], b = samples[i + 1]
        var result = Array(samples.prefix(i + 1))
        guard time > a.time else { return result }
        let fraction = time.timeIntervalSince(a.time) / b.time.timeIntervalSince(a.time)
        func blend(_ x: Double?, _ y: Double?) -> Double? {
            guard let x, let y else { return nil }
            return x + (y - x) * fraction
        }
        var levels = [Component: Double]()
        for (key, value) in a.levels {
            levels[key] = blend(value, b.levels[key])
        }
        let speeds = a.speeds.indices.map { blend(a.speed($0), b.speed($0)) }
        result.append(DisplayFrame(time: time, levels: levels, speeds: speeds))
        return result
    }
}
