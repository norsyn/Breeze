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
        if CommandLine.arguments.contains("--live-test") {
            control.completed = { ok, result in
                print(result)
                exit(ok ? 0 : 1)
            }
            control.choose(.test)
            return
        }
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
    @objc func systemMode() { control.choose(.system) }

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
    print("Control model match", modelID() == "Mac17,13")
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
