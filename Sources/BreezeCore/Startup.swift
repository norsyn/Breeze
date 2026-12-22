import Foundation

public struct Startup {
    private let defaults: UserDefaults
    private let hardware: Hardware?

    public init(defaults: UserDefaults, hardware: Hardware?) {
        self.defaults = defaults
        self.hardware = hardware
    }

    public var remember: Bool {
        get { defaults.object(forKey: "rememberMode") as? Bool ?? (hardware == .mini) }
        nonmutating set { defaults.set(newValue, forKey: "rememberMode") }
    }

    public func record(_ mode: Mode) {
        guard mode == .system || mode == .curves else { return }
        if defaults.string(forKey: "lastCoolingMode") != mode.rawValue {
            defaults.set(mode.rawValue, forKey: "lastCoolingMode")
        }
    }

    public func shouldResume(_ sample: Snapshot, now: Date, thermal: ProcessInfo.ThermalState) -> Bool {
        guard remember, let hardware, defaults.string(forKey: "lastCoolingMode") == Mode.curves.rawValue else { return false }
        var coverage = Coverage(hardware: hardware)
        do {
            try coverage.check(sample, owned: false, previous: now, thermal: thermal)
            return true
        } catch { return false }
    }
}
