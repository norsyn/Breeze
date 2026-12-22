// Sensor grouping adapted from FanCurve's Hardware.swift. See LICENSE-FanCurve.
import Foundation

public struct Sensor: Identifiable, Codable {
    public let id: String
    public let value: Double
    public let group: Component
    public init?(_ key: String, _ temperature: Double?) {
        guard let t = temperature, t > 5, t < 130 else { return nil }
        id = key
        value = t
        group = Component.identify(key)
    }
}

public struct Fan: Identifiable, Codable {
    public let id: Int
    public let actual: Double?
    public let manual: Bool?
    public let limits: ClosedRange<Double>?

    public init(id: Int, actual: Double?, low: Double?, high: Double?, manual: Bool? = nil) {
        self.manual = manual
        self.id = id
        self.actual = actual.flatMap { (0...30000).contains($0) ? $0 : nil }
        if let low, let high, low > 0, high > low, high <= 30000 {
            limits = low...high
        } else { limits = nil }
    }

    public func rpm(_ fraction: Double?) -> Double? {
        guard let fraction, let limits else { return nil }

        return limits.lowerBound + min(1, max(0, fraction)) * (limits.upperBound - limits.lowerBound)
    }
}

public struct Snapshot: Codable {
    public let time: Date
    public let sensors: [Sensor]
    public let fans: [Fan]
    public var fastest: Double? { fans.compactMap(\.actual).max() }

    public func hottest(_ group: Component? = nil) -> Sensor? {
        sensors.lazy.filter { group == nil ? $0.group != .other : $0.group == group }.max { $0.value < $1.value }
    }
    // Preserve probe order so tied readings select the same header and driver.
    private var peaks: [Component: Int] {
        var result = [Component: Int]()
        for (index, sensor) in sensors.enumerated() where sensor.group != .other {
            if let previous = result[sensor.group], sensors[previous].value >= sensor.value { continue }
            result[sensor.group] = index
        }
        return result
    }

    public var temperatures: [Component: Double] {
        peaks.mapValues { sensors[$0].value }
    }

    // Only compact the reply. Control and safety checks use every probe.
    public func forDisplay(detailed: Bool) -> Snapshot {
        if detailed { return self }
        return Snapshot(time: time, sensors: peaks.values.sorted().map { sensors[$0] }, fans: fans)
    }
}

public final class Monitor {
    private let smc: SMC
    private let keys: [String]
    private let classified: [String]
    private let count: Int
    private var ranges: [ClosedRange<Double>] = []
    public init() throws {
        let reader = try SMC()
        smc = reader
        keys = reader.allKeys().filter { key in
            guard key.hasPrefix("T"), let type = try? reader.read(key).type else { return false }
            return type == "flt " || type == "sp78"
        }.sorted()
        classified = keys.filter { Component.identify($0) != .other }
        let n = reader.readDouble("FNum") ?? 0
        count = (0...8).contains(n) ? Int(n) : 0
    }

    public func sample(includeOther: Bool = false, recheckLimits: Bool = true) -> Snapshot {
        let values = (includeOther ? keys : classified).compactMap { Sensor($0, smc.readDouble($0)) }
        let fans = (0..<count).map { i in
            let cached = !recheckLimits && ranges.count == count ? ranges[i] : nil
            let mode = smc.readDouble(Hardware.current?.modeKey(i) ?? "F\(i)md")
            let manual: Bool? = mode.flatMap { value in
                if Hardware.current == .mini && value != 0 && value != 1 { return nil }
                return value != 0
            }
            return Fan(id: i, actual: smc.readDouble("F\(i)Ac"),
                       low: cached?.lowerBound ?? smc.readDouble("F\(i)Mn"),
                       high: cached?.upperBound ?? smc.readDouble("F\(i)Mx"), manual: manual)
        }
        if !recheckLimits && ranges.count != count { ranges = fans.compactMap(\.limits) }
        return Snapshot(time: Date(), sensors: values, fans: fans)
    }
}

extension Sensor {
    public var label: String {
        switch id {
        case "TH0x": return "SSD · NAND flash"
        case "TH0a", "TH0b": return "Storage vicinity · estimated"
        case "TB0T": return "Battery pack"
        case "TB1T", "TB2T": return "Battery probe \(id.dropFirst(2).prefix(1))"
        case "Tp1E": return "CPU · cluster aggregate"
        case "TPMP": return "Package · estimated"
        case "Ts0P", "Ts1P": return "Proximity probe"
        default: break
        }
        let index = id.suffix(2)
        switch id.prefix(2) {
        case "Tp": return "CPU · \(id.hasPrefix("Tp1") ? "cluster" : "super core bank") \(index)"
        case "Tm": return "CPU · performance bank \(index)"
        case "Tg": return "GPU · probe \(index)"
        case "Ts": return "SoC vicinity · estimated"
        case "TV": return "Virtual / board · estimated"
        default: break
        }
        if ["TPD","TRD","TUD"].contains(String(id.prefix(3))) {
            return "Thermal bank \(id.dropFirst().prefix(2)) · \(id.last == "X" ? "peak" : String(id.suffix(1)))"
        }
        return "Unclassified"
    }
}
