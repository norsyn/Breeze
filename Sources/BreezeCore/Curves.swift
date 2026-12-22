import Foundation

public enum Component: String, CaseIterable, Codable, Identifiable {
    case cpu = "CPU", gpu = "GPU", ssd = "SSD", battery = "Battery", other = "Other"
    public var id: String { rawValue }
    public static let controlled: [Self] = [.cpu, .gpu, .ssd, .battery]

    public static func identify(_ key: String) -> Self {
        if key.hasPrefix("Tg") { return .gpu }
        if key.hasPrefix("Tp") || key.hasPrefix("Tm") { return .cpu }
        if key == "TH0x" { return .ssd }
        if ["TB0T","TB1T","TB2T"].contains(key) { return .battery }
        return .other
    }

    public var suggestion: Curve {
        switch self {
        case .cpu: return Curve(start: 58, full: 90)
        case .gpu: return Curve(start: 55, full: 85)
        case .ssd: return Curve(start: 45, full: 65)
        case .battery: return Curve(start: 37, full: 44)
        case .other: return Curve(start: 0, full: 0)
        }
    }
    public var startRange: ClosedRange<Int> {
        switch self {
        case .cpu, .gpu: return 40...68
        case .ssd: return 35...50
        case .battery: return 30...38
        case .other: return 0...0
        }
    }
    public var fullRange: ClosedRange<Int> {
        switch self {
        case .cpu: return 75...92
        case .gpu: return 72...90
        case .ssd: return 55...68
        case .battery: return 40...45
        case .other: return 0...0
        }
    }
}

public struct Curve: Codable, Equatable {
    public var start: Int
    public var full: Int
    public init(start: Int, full: Int) { self.start = start; self.full = full }
    public enum Level { case below, cooling, full }

    public func level(at temperature: Double?) -> Level? {
        guard let temperature, temperature.isFinite else { return nil }
        if temperature >= Double(full) { return .full }
        return temperature >= Double(start) ? .cooling : .below
    }

    public func demand(_ t: Double) -> Double {
        (t - Double(start)) / Double(max(1, full - start))
    }
}

public struct Settings: Codable, Equatable {
    public var curves = Dictionary(uniqueKeysWithValues: Component.controlled.map { ($0, $0.suggestion) })
    public var rise = 1
    public var fall = 10
    public var hold = 5
    public init() {}
    public var valid: Bool {
        (1...5).contains(rise) && (1...90).contains(fall) && (0...30).contains(hold) &&
        Component.controlled.allSatisfy { c in
            guard let curve = curves[c] else { return false }
            return c.startRange.contains(curve.start) && c.fullRange.contains(curve.full)
        }
    }
}

public struct ControlFault: Error, CustomStringConvertible {
    public let description: String
    public init(_ message: String) { description = message }
}

public struct Regulator {
    private var last: Double?
    private var falling: Double?
    private var filtered = 0.0
    public private(set) var driver: Component?
    public var cooling: Bool { falling != nil }
    public private(set) var belowStart = false
    private var active = false
    public init() {}

    // Compare normalized demands first. A change in the winning component
    // does not restart the cooldown. nil returns fan control to automatic.
    public mutating func step(_ temperatures: [Component: Double], now: Double, settings: Settings, hardware: Hardware = .notebook) throws -> Double? {
        guard settings.valid else { throw ControlFault("Invalid curve") }
        let dt = now - (last ?? now)
        guard dt >= 0, dt < 5 else { throw ControlFault("Sampling interrupted") }
        var demand = -Double.infinity
        var cool = true
        for c in hardware.components {
            guard let t = temperatures[c], t.isFinite, t > 5, t < 130,
                  let curve = settings.curves[c] else { throw ControlFault("Missing \(c.rawValue) temperature") }
            if curve.demand(t) > demand { demand = curve.demand(t); driver = c }
            if t > Double(curve.start) - (c == .battery ? 1 : 3) { cool = false }
        }
        belowStart = demand < 0
        if belowStart { driver = nil }
        if demand >= 0 { active = true }
        let target = max(0, min(1, demand))
        if last == nil || target >= 1 {
            filtered = target
            falling = nil
        } else if target >= filtered {
            falling = nil
            filtered += (target - filtered) * (1 - exp(-dt / Double(settings.rise)))
        } else {
            let since = falling ?? (now - dt)
            falling = since
            let duration = max(0, min(dt, now - since - Double(settings.hold)))
            filtered += (target - filtered) * (1 - exp(-duration / Double(settings.fall)))
        }
        last = now
        if cool && filtered < 0.01 { active = false; filtered = 0 }
        return active ? filtered : nil
    }
}
