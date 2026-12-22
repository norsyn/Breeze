import AppKit
import SwiftUI
import BreezeCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let model = Model()
    let control = Controller()
    private let poller = Poller()
    private let popover = NSPopover()
    private var item: NSStatusItem!
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        control.settings = { [weak self] in self?.model.settings ?? Settings() }
        control.includeOther = { [weak self] in self?.model.detailed ?? false }
        control.receive = { [weak self] sample in
            self?.model.usingHelper = true
            self?.model.receive(sample)
        }
        control.completed = { [weak self] _, _ in
            self?.model.usingHelper = false
            self?.tick()
        }
        if CommandLine.arguments.contains("--validate-mini") {
            guard Hardware.current == .mini else { exit(1) }
            validateMini()
            return
        }
        if CommandLine.arguments.contains("--live-test") {
            control.completed = { ok, result in
                print(result)
                exit(ok ? 0 : 1)
            }
            control.choose(.test)
            return
        }
        // Only the ordinary app can restore a mode. Tests never read or save it.
        control.startup = model.startup
        var firstSample = true
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let button = item.button!
        button.image = NSImage(systemSymbolName: "wind", accessibilityDescription: "Breeze")
        button.imagePosition = .imageLeading
        button.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        button.target = self
        button.action = #selector(toggle)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        popover.delegate = self
        popover.behavior = .transient
        model.refresh = { [weak self] in
            guard let self else { return }
            if firstSample, let sample = self.model.sample {
                firstSample = false
                if !self.control.busy && !self.control.active,
                   self.control.startup?.shouldResume(sample, now: Date(), thermal: ProcessInfo.processInfo.thermalState) == true {
                    self.control.choose(.curves)
                }
            }
            let warning = self.model.warning
            let title = NSMutableAttributedString(string: " " + self.model.title)
            if warning != nil && self.model.display != .speed, let end = title.string.firstIndex(of: "°") {
                let range = NSRange(title.string.startIndex...end, in: title.string)
                title.addAttribute(.foregroundColor, value: NSColor.systemOrange, range: range)
            }
            if button.attributedTitle != title { button.attributedTitle = title }
            button.toolTip = warning.map { "\($0.rawValue) near Full" } ?? "Breeze · Peak \(self.model.units.rawValue) and fastest fan RPM"
        }
        model.refresh?()
        tick()
        let timer = Timer(timeInterval: 2, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sleepSoon), name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
    }

    // Attended diagnostic. Use the normal controller and transient settings.
    private func validateMini() {
        var settings = Settings()
        settings.curves[.cpu]?.start = 40
        control.settings = { settings }
        var phase = 0
        var began: TimeInterval?
        var peak = 0.0
        var passed = false
        control.completed = { ok, message in
            print(message)
            exit(ok && passed ? 0 : 1)
        }
        control.receive = { [weak self] sample in
            guard let self, let fan = sample.fans.first, let rpm = fan.actual else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if began == nil { began = now }
            let elapsed = now - (began ?? now)
            print(sample.time, phase, fan.manual == true ? "manual" : "auto", rpm, sample.temperatures[.cpu] ?? -1)
            fflush(stdout)
            if fan.manual == true { peak = max(peak, rpm) }
            // Switch after the current reply has finished updating the controller.
            DispatchQueue.main.async {
                guard self.control.active, !self.control.busy else { return }
                switch phase {
                case 0, 2:
                    guard elapsed >= 12 else { return }
                    passed = peak >= (phase == 0 ? 1100 : 4410)
                    phase += 1
                    self.control.choose(.system)
                default:
                    guard fan.manual == false else { self.control.stop("Automatic mode unconfirmed"); return }
                    guard passed else { self.control.stop("Measured speed below test threshold"); return }
                    if phase == 3 { self.control.stop(); return }
                    phase = 2
                    began = nil
                    peak = 0
                    passed = false
                    self.control.choose(.full)
                }
            }
        }
        control.choose(.curves)
    }

    func applicationWillTerminate(_ notification: Notification) { control.stop() }

    @objc func sleepSoon() { control.stop("Sleep interrupted control.") }

    @objc func woke() {
        model.clear(nil)
        tick()
    }

    @objc func tick() {
        if let date = model.sample?.time, Date().timeIntervalSince(date) > 8 { model.clear("Waiting for fresh data") }
        if !control.active { poller.poll(model) }
    }

    func popoverDidClose(_ notification: Notification) {
        model.detailed = false
        popover.contentViewController = nil
    }

    @objc func quit() { NSApp.terminate(nil) }
    @objc func systemMode() { control.select(.system) }

    @objc func toggle() {
        if NSApp.currentEvent?.type == .rightMouseUp, let button = item.button {
            popover.performClose(nil)
            let menu = NSMenu()
            menu.addItem(withTitle: "Return to System", action: #selector(systemMode), keyEquivalent: "").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit Breeze", action: #selector(quit), keyEquivalent: "q").target = self
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button)
            return
        }
        if popover.isShown { popover.performClose(nil) }
        else { show() }
    }

    func show() {
        guard let button = item?.button else { return }
        if popover.contentViewController == nil {
            popover.contentViewController = NSHostingController(rootView: Panel(model: model, control: control))
        }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }
}

try MainActor.assumeIsolated {
if CommandLine.arguments.contains("--verify-bundle") {
    do {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/BreezeHelper")
        _ = try Controller.verifiedHelper(Data(contentsOf: helper))
        print("Bundle and helper verified")
        exit(0)
    } catch {
        fputs("Bundle verification failed.\n", stderr)
        exit(1)
    }
}
if CommandLine.arguments.contains("--diagnostics") || CommandLine.arguments.contains("--sample") {
    let sample = try Monitor().sample(includeOther: true)
    print("Breeze", Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "source")
    print("Model", modelID(), ProcessInfo.processInfo.operatingSystemVersionString)
    print("Control model match", Hardware.current != nil)
    if Hardware.current == .mini, let fault = UserDefaults.standard.string(forKey: "lastSensorFault") {
        print("Last sensor fault", fault)
    }
    print("Automatic fan service installed", AutomaticAccess.installed)
    print("Last selected mode", UserDefaults.standard.string(forKey: "lastCoolingMode") ?? Mode.system.rawValue)
    for group in Component.allCases {
        print(group.rawValue, sample.sensors.filter { $0.group == group }.count, "probes")
    }
    for fan in sample.fans {
        print("Fan", fan.id + 1, fan.limits.map { "\(Int($0.lowerBound))–\(Int($0.upperBound)) RPM" } ?? "Unknown limits",
              fan.manual.map { $0 ? "manual" : "automatic" } ?? "unknown")
    }
    exit(0)
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.setActivationPolicy(.accessory)
application.delegate = delegate
withExtendedLifetime(delegate) { application.run() }
}
