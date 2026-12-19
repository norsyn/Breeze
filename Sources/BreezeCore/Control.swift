import Foundation

public struct Coverage {
    private var baseline = Set<String>()
    public init() {}

    public mutating func check(_ frame: Snapshot, owned: Bool, previous: Date, thermal: ProcessInfo.ThermalState) throws {
        guard abs(frame.time.timeIntervalSince(previous)) < 5,
              frame.fans.count == 2, frame.fans.allSatisfy({ $0.manual == owned && $0.actual != nil }),
              frame.fans.map({ $0.limits }) == [2000.0...8400.0, 2000.0...9072.0],
              frame.temperatures.count == 4, thermal == .nominal || thermal == .fair else {
            throw ControlFault("Thermal state, fan mode or readings changed")
        }
        let valid = Set(frame.sensors.filter { $0.group != .other }.map(\.id))
        if baseline.isEmpty { baseline = valid }
        guard baseline.isSubset(of: valid), valid.contains("TH0x"), valid.contains("TB0T"),
              valid.contains("Tp00"), valid.contains("Tm00"), valid.contains("Tg0U") else {
            throw ControlFault("Incomplete sensor coverage")
        }
    }
}

// Preserve takeover RPM under load. Limit downward steps while easing back
// to automatic. Only normal Adaptive samples pass through this policy.
public struct Handoff {
    private var floor: [Double] = []
    private var last: Double?
    public init() {}
    public mutating func begin(_ speeds: [Double], at now: Double) {
        floor = speeds
        last = now
    }
    public mutating func targets(_ fans: [Fan], previous: [Int], demand: Double?, cool: Bool,
                                 now: Double) throws -> [Int]? {
        guard let last, fans.count == 2, floor.count == 2, previous.count == 2 else {
            throw ControlFault("Missing takeover speed")
        }
        let change = min(1, max(0, now - last)) * 250
        self.last = now
        var ready = demand == nil
        let targets = try fans.enumerated().map { i, fan -> Int in
            guard let rpm = fan.rpm(demand ?? 0), let limits = fan.limits else {
                throw ControlFault("Missing fan limits")
            }
            if cool { floor[i] = max(limits.lowerBound, floor[i] - change) }
            let request = max(floor[i], rpm, Double(previous[i]) - change)
            if request > limits.lowerBound { ready = false }
            return Int(min(limits.upperBound, request).rounded())
        }
        return ready || (demand == nil && !cool) ? nil : targets
    }
}

public struct Watchdog {
    public private(set) var armed = false
    public init() {}
    public mutating func heartbeat(_ byte: UInt8) { armed = byte != 0 }
    public func recover(_ restore: () -> Bool) throws {
        if armed && !restore() { throw ControlFault("WARNING: auto recovery unconfirmed. Restart Mac.") }
    }
}

// One line per request. There is at most one outstanding request per session.
public struct Update: Codable {
    public let sample: Snapshot
    public let owned: Bool
    public let driver: Component?
    public let demand: Double
    public let cooling: Bool
    public init(_ sample: Snapshot, owned: Bool, regulator: Regulator, demand: Double?) {
        self.sample = sample
        self.owned = owned
        driver = regulator.driver
        self.demand = demand ?? 0
        cooling = regulator.cooling || demand == nil && owned
    }
}

public struct ResponseBuffer {
    private var data = Data()
    public init() {}
    public mutating func consume(_ bytes: ArraySlice<UInt8>) throws -> Update? {
        data.append(contentsOf: bytes)
        guard data.count <= 65536 else { throw ControlFault("Invalid helper response") }
        guard data.last == 10 else { return nil }
        defer { data.removeAll(keepingCapacity: true) }
        return try JSONDecoder().decode(Update.self, from: data)
    }
}

// The worker enforces its own deadline, independent of the app's countdown.
// Delayed repeats cannot renew an expired Full Blast request.
public struct BlastTimer {
    private var began: Double?
    public init() {}
    public mutating func expired(_ mode: Mode, now: Double) -> Bool {
        guard mode == .full else { began = nil; return false }
        if began == nil { began = now }
        return now - (began ?? now) >= 60
    }
}
