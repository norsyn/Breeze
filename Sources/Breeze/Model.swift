import AppKit
import ServiceManagement
import BreezeCore

enum Display: String, CaseIterable {
    case both = "Temperature + RPM", temp = "Temperature", speed = "RPM"
}

enum Graph: String, CaseIterable {
    case both = "Both", first = "Fan 1", second = "Fan 2"
}

final class Model: ObservableObject {
    @Published var settings: Settings {
        didSet {
            defaults?.set(try? JSONEncoder().encode(settings), forKey: "componentSettings")
            refresh?()
        }
    }
    @Published var display: Display {
        didSet {
            defaults?.set(display.rawValue, forKey: "display")
            refresh?()
        }
    }
    @Published private(set) var sample: Snapshot?
    @Published private(set) var error: String?
    private var buffer = HistoryBuffer<Frame>()
    var history: [Frame] {
        guard let end = buffer.last?.time else { return [] }
        return buffer.recent { end.timeIntervalSince($0.time) <= Double(minutes * 60) }
    }
    // Include the delay and a preceding point for the left edge.
    var playbackHistory: [Frame] {
        guard let end = buffer.last?.time else { return [] }
        let span = Double(minutes * 60) + Frame.delay + 8
        return buffer.recent { end.timeIntervalSince($0.time) <= span }
    }
    var latest: Frame? { buffer.last }
    var detailed = false
    var usingHelper = false
    private let defaults: UserDefaults?
    @Published var minutes: Int {
        didSet { defaults?.set(minutes, forKey: "minutes") }
    }
    @Published var decimals: Bool {
        didSet { defaults?.set(decimals, forKey: "temperatureDecimals"); refresh?() }
    }
    @Published var units: Degrees {
        didSet { defaults?.set(units.rawValue, forKey: "units"); refresh?() }
    }
    @Published var warn: Bool {
        didSet { defaults?.set(warn, forKey: "warn"); refresh?() }
    }
    let startup: Startup?
    @Published var rememberMode: Bool {
        didSet { startup?.remember = rememberMode }
    }
    @Published var login = SMAppService.mainApp.status == .enabled
    @Published var loginMessage = ""
    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            loginMessage = SMAppService.mainApp.status == .requiresApproval ? "Approve Breeze in Login Items." : ""
        } catch { loginMessage = error.localizedDescription }
        login = SMAppService.mainApp.status == .enabled
    }
    var warning: Component? {
        guard warn, let latest else { return nil }
        return Component.controlled.first { c in
            guard let value = latest.levels[c], let curve = settings.curves[c] else { return false }
            return value >= Double(curve.full) - 3
        }
    }
    @Published var graph: Graph {
        didSet { defaults?.set(graph.rawValue, forKey: "graph") }
    }
    var refresh: (() -> Void)?
    var peak: Sensor? { sample?.hottest() }
    var title: String {
        guard sample != nil else { return error == nil ? "…" : "—" }
        let temp = peak.map { "\(units.reading($0.value, decimals: decimals))°" } ?? "—"
        let rpm = sample?.fastest.map { String(Int($0.rounded())) } ?? "—"
        switch display {
        case .both: return "\(temp)  \(rpm)"
        case .temp: return temp
        case .speed: return rpm
        }
    }

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        startup = defaults.map { Startup(defaults: $0, hardware: Hardware.current) }
        rememberMode = startup?.remember ?? false
        let window = defaults?.integer(forKey: "minutes") ?? 0
        minutes = [1, 5, 10].contains(window) ? window : 5
        decimals = defaults?.bool(forKey: "temperatureDecimals") ?? false
        units = defaults?.string(forKey: "units").flatMap(Degrees.init) ?? .celsius
        warn = defaults?.bool(forKey: "warn") ?? false
        graph = defaults?.string(forKey: "graph").flatMap(Graph.init) ?? .both
        settings = defaults?.data(forKey: "componentSettings").flatMap { try? JSONDecoder().decode(Settings.self, from: $0) }.flatMap { $0.valid ? $0 : nil } ?? Settings()
        display = defaults?.string(forKey: "display").flatMap(Display.init) ?? .both
    }

    func clear(_ message: String?) {
        buffer = HistoryBuffer()
        sample = nil
        error = message
        refresh?()
    }

    func receive(_ reading: Snapshot) {
        if let prior = buffer.last, !(0...8).contains(reading.time.timeIntervalSince(prior.time)) { clear(nil) }
        if error != nil { error = nil }
        buffer.append(Frame(reading))
        sample = reading
        refresh?()
    }
}

// All SMC work runs serially away from UI event handling.
final class Poller {
    private let queue = DispatchQueue(label: "Breeze.read", qos: .utility)
    private var monitor: Monitor?
    private var last: Date?
    private var busy = false
    func poll(_ model: Model) {
        guard !busy else { return }
        busy = true
        let detailed = model.detailed
        queue.async {
            do {
                if let previous = self.last, Date().timeIntervalSince(previous) > 8 { self.monitor = nil }
                if self.monitor == nil { self.monitor = try Monitor() }
                let reading = self.monitor!.sample(includeOther: detailed, recheckLimits: false)
                self.last = reading.time
                if reading.sensors.isEmpty || reading.fans.isEmpty { self.monitor = nil }
                DispatchQueue.main.async {
                    self.busy = false
                    if !model.usingHelper { model.receive(reading) }
                }
            } catch {
                DispatchQueue.main.async {
                    self.busy = false
                    if !model.usingHelper { model.clear(String(describing: error)) }
                }
            }
        }
    }
}
