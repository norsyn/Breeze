import Foundation

public struct Coverage {
    private var baseline = Set<String>()
    private let hardware: Hardware
    public init(hardware: Hardware = .notebook) { self.hardware = hardware }

    private var gapStart: Double?
    private var goodSamples = 0
    public enum Decision { case ready, releaseToSystem }

    public mutating func check(_ frame: Snapshot, owned: Bool, previous: Date, thermal: ProcessInfo.ThermalState) throws {
        _ = try decision(frame, owned: owned, previous: previous, thermal: thermal, mode: .system, now: 0)
    }

    public mutating func decision(_ frame: Snapshot, owned: Bool, previous: Date, thermal: ProcessInfo.ThermalState,
                                  mode: Mode, now: Double) throws -> Decision {
        guard abs(frame.time.timeIntervalSince(previous)) < 5 else { throw ControlFault("Sensor sample delayed") }
        guard thermal == .nominal || thermal == .fair else { throw ControlFault("Elevated thermal pressure") }
        guard hardware.matches(frame.fans, owned: owned) else {
            throw ControlFault("Unexpected fan count, range, mode or tachometer reading")
        }
        let groups = Set(frame.temperatures.keys)
        guard groups == Set(hardware.components) else {
            let missing = hardware.components.filter { !groups.contains($0) }.map(\.rawValue)
            throw ControlFault(missing.isEmpty ? "Unexpected sensor group" : "Missing readings for " + missing.joined(separator: ", "))
        }
        let valid = Set(frame.sensors.filter { $0.group != .other }.map(\.id))
        if hardware == .mini {
            // The available CPU and GPU banks vary between samples. Require the persistent
            // probes and use every additional valid probe for peak demand.
            let required: Set<String> = ["TH0x", "Tm0p", "Tm1p", "Tp0m", "Tp0q", "Tp0v", "Tp2Q", "Tp2T", "Tp2W", "Tg04", "Tg05",
                "Tg0K", "Tg0L", "Tg0X", "Tg0Y", "Tg0j", "Tg0k", "Tg0y", "Tg0z",
                "Tg1E", "Tg1F", "Tg1U", "Tg1V", "Tg1c", "Tg1d", "Tg1k", "Tg1l"]
            let missing = required.subtracting(valid)
            guard valid.filter({ $0.hasPrefix("Tg") }).count >= 20 else {
                throw ControlFault("Too few GPU readings")
            }
            if !missing.isEmpty {
                guard mode == .curves, (missing.isSubset(of: ["Tg1k", "Tg1l"]) || missing.isSubset(of: ["Tg1c", "Tg1d"])) else {
                    throw ControlFault("Missing probes " + missing.sorted().joined(separator: " "))
                }
                gapStart = gapStart ?? now
                goodSamples = 0
            }
            if let start = gapStart {
                guard mode == .curves, now >= start, now - start < 10 else {
                    throw ControlFault("GPU readings did not stabilize")
                }
                if missing.isEmpty { goodSamples += 1 }
                guard goodSamples >= 2 else { return .releaseToSystem }
                gapStart = nil
            }
            return .ready
        }
        if baseline.isEmpty { baseline = valid }
        guard baseline.isSubset(of: valid), valid.contains("TH0x"), valid.contains("TB0T"),
              valid.contains("Tp00"), valid.contains("Tm00"), valid.contains("Tg0U") else {
            throw ControlFault("Incomplete sensor coverage")
        }
        return .ready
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
        guard let last, (1...2).contains(fans.count), floor.count == fans.count, previous.count == fans.count else {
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
    private let waitingForGPU: Bool?
    public enum Phase: String {
        case waiting = "Checking sensors…"
        case idle = "System Idle"
        case adaptive = "Adaptive Cooling"
        case cooldown = "Cooling Down"
    }
    public var phase: Phase {
        if waitingForGPU == true { return .waiting }
        if !owned { return .idle }
        return cooling || driver == nil ? .cooldown : .adaptive
    }

    public var phaseDetail: String {
        let percent = Int((demand * 100).rounded())
        switch phase {
        case .idle, .waiting: return "macOS controls fan speed"
        case .adaptive: return "\(driver?.rawValue ?? "Breeze") · \(percent)% demand"
        case .cooldown: return percent == 0 ? "Returning to macOS" : "\(percent)% demand remaining"
        }
    }

    public init(_ sample: Snapshot, owned: Bool, regulator: Regulator, demand: Double?, waitingForGPU: Bool = false) {
        self.waitingForGPU = waitingForGPU ? true : nil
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

// The mini can still report the old mode after accepting a write. Require a
// sustained acknowledgement, including when unwinding an interrupted takeover.
public enum MiniMode {
    // Background usleep calls can be coalesced past the three-second reply
    // deadline. poll with no descriptors waits without accumulating that delay.
    // An interrupted wait must never shorten the confirmation interval.
    public static func wait(milliseconds: Int32) {
        let deadline = ProcessInfo.processInfo.systemUptime + Double(milliseconds) / 1000
        var remaining = milliseconds
        repeat {
            if poll(nil, 0, remaining) < 0 && errno != EINTR {
                usleep(UInt32(remaining) * 1000)
            }
            remaining = Int32(ceil((deadline - ProcessInfo.processInfo.systemUptime) * 1000))
        } while remaining > 0
    }

    public static func confirm(manual: Bool, read: () -> Double?, pause: () -> Void,
                               release: () -> Void = {}) -> Bool {
        let needed = manual ? 3 : 31
        var consecutive = 0
        if !manual { release() }
        for attempt in 0..<48 {
            let value = read()
            if value == (manual ? 1 : 0) {
                consecutive += 1
                if consecutive == needed { return true }
            } else {
                consecutive = 0
                if !manual && value == 1 && attempt % 4 == 3 { release() }
            }
            pause()
        }
        return false
    }
}
