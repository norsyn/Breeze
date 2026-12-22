import AppKit
import CryptoKit
import Security
import BreezeCore

// Sessions require interactive macOS authorization. Only an exact, verified
// copy of the bundled helper executes in a fresh root-owned directory.
final class Controller: ObservableObject {
    @Published private(set) var mode = Mode.system
    @Published private(set) var status = ""
    @Published private(set) var busy = false
    @Published private(set) var active = false
    private var socketPath = ""
    private var listener: Int32 = -1
    private var client: Int32 = -1
    private var pending: Date?
    private var requested = Mode.system
    private var buffer = ResponseBuffer()
    private var bytes = [UInt8](repeating: 0, count: 32768)
    var receive: ((Snapshot) -> Void)?
    var includeOther: () -> Bool = { false }
    private var observer: NSObjectProtocol?

    init() {
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil, queue: .main) { [weak self] note in
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
               Self.isController(app) { self?.stop("Another fan app opened.") }
        }
    }
    deinit {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }
    private var timer: Timer?
    private var process: Process?
    private var stopReason = ""
    private var clock = Date()
    private var connected = false
    private var deadline = Date.distantFuture
    var settings: () -> Settings = { Settings() }
    var completed: ((Bool, String) -> Void)?

    private static func isController(_ app: NSRunningApplication) -> Bool {
        ["com.crystalidea.macsfancontrol", "com.macstadium.fancurve"].contains(app.bundleIdentifier ?? "")
            || ["FanCurve","Macs Fan Control","TG Pro","MacPulse"].contains(app.localizedName ?? "")
    }

    static var conflict: Bool { NSWorkspace.shared.runningApplications.contains(where: isController) }

    var startup: Startup?
    func select(_ mode: Mode) {
        if mode == .system { startup?.record(.system) }
        choose(mode)
    }

    func choose(_ new: Mode) {
        if new == .system {
            if active && mode == .system { return }
            if !active || mode == .test { stop(); return }
            mode = .system
            status = "Returning control to macOS…"
            busy = true
            sent = .distantPast
            pulse()
            return
        }
        guard !busy else { return }
        if Self.conflict {
            if active { stop("Another fan app opened."); return }
            status = "Quit Macs Fan Control or other fan apps first."
            completed?(false, status)
            return
        }
        if active && mode == new { return }
        if mode != new { deadline = Date.distantFuture }
        mode = new
        if active {
            status = "Checking fan speed…"
            sent = .distantPast
            pulse()
            return
        }
        do { try authorize() }
        catch {
            cleanup()
            status = String(describing: error)
            completed?(false, status)
        }
    }

    static func verifiedHelper(_ data: Data) throws -> String {
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard hash == Bundle.main.object(forInfoDictionaryKey: "BreezeHelperSHA256") as? String,
              SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &code) == errSecSuccess,
              let code, SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess else {
            throw ControlFault("Bundle integrity check failed. Reinstall Breeze.")
        }
        return hash
    }

    private func authorize() throws {
        let path = "/Applications/Breeze.app/Contents/Helpers/BreezeHelper"
        guard Bundle.main.bundlePath == "/Applications/Breeze.app", Hardware.current != nil,
              let data = FileManager.default.contents(atPath: path) else {
            throw ControlFault("Control requires an installed app on supported hardware.")
        }
        let hash = try Self.verifiedHelper(data)
        socketPath = "/tmp/breeze-" + UUID().uuidString
        listener = try Channel.open(socketPath, server: true)
        guard chmod(socketPath, 0o600) == 0 else { throw ControlFault("Cannot protect the control socket") }
        _ = fcntl(listener, F_SETFL, O_NONBLOCK)
        // There are no user-entered strings in this command. Preserve output
        // on both success and failure so an interrupted test can be diagnosed.
        let script = """
        set -eu
        umask 077
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin
        d=$(/usr/bin/mktemp -d /private/var/tmp/breeze.XXXXXXXX)
        trap '/bin/rm -f "$d/helper"; /bin/rmdir "$d"' EXIT
        /bin/cp "\(path)" "$d/helper"
        /bin/chmod 500 "$d/helper"
        test "$(/usr/bin/shasum -a 256 "$d/helper" | /usr/bin/cut -d ' ' -f 1)" = '\(hash)'
        "$d/helper" '\(socketPath)' \(getpid()) 2>&1
        """
        let task = Process()
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-e", "on run argv", "-e", "do shell script (item 1 of argv) with prompt \"Breeze needs temporary permission to control fan speed.\" with administrator privileges", "-e", "end run", script]
        task.standardOutput = pipe
        task.standardError = pipe
        task.terminationHandler = { [weak self] task in
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async {
                guard let self else { return }
                let ok = task.terminationStatus == 0 && self.connected && self.stopReason.isEmpty && output.contains("Automatic mode restored")
                let result = self.stopReason.isEmpty ? output : self.stopReason + " " + output
                self.cleanup()
                self.status = result.isEmpty ? "Session ended" : result.contains("(-128)") ? "Authorization canceled." : String(result.prefix(220))
                self.completed?(ok, result)
            }
        }
        stopReason = ""
        busy = true
        status = "Waiting for macOS approval…"
        try task.run()
        process = task
        clock = Date()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.pulse() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private var sent = Date.distantPast
    private func pulse() {
        let now = Date()
        defer { clock = now }
        if abs(now.timeIntervalSince(clock)) > 4 {
            stop("Control interrupted or another fan app opened.")
            return
        }
        if client < 0 {
            let fd = accept(listener, nil, nil)
            guard fd >= 0 else { return }
            var uid = uid_t.max, gid = gid_t.max
            guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0, getpeereid(fd, &uid, &gid) == 0, uid == 0 else { close(fd); return }
            guard !Self.conflict else { close(fd); stop("Another fan app opened."); return }
            client = fd
            var one: Int32 = 1
            _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            _ = fcntl(fd, F_SETFL, O_NONBLOCK)
            status = "Checking fan speed…"
        }
        if let start = pending {
            guard now.timeIntervalSince(start) <= 3 else { stop("Helper timeout."); return }
            let n = recv(client, &bytes, bytes.count, MSG_DONTWAIT)
            if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
            guard n > 0 else { stop(); return }
            do {
                guard let update = try buffer.consume(bytes.prefix(n)) else { return }
                pending = nil
                connected = true
                if !active { active = true }
                receive?(update.sample)
                if requested == mode {
                    if busy { busy = false }
                    switch mode {
                    case .system:
                        status = "macOS manages cooling · access ready"
                        // A slow handoff can consume the entire polling interval.
                        // Let the caller close the session before another request.
                        if Hardware.current == .mini { return }
                    case .full, .test:
                        if mode == .full && (!update.owned || now >= deadline) {
                            choose(.system)
                            return
                        }
                        let remaining = max(0, Int(ceil(deadline.timeIntervalSince(now))))
                        status = "\(mode == .test ? "Test" : "Full Blast") · back to macOS in \(remaining)s"
                    case .curves:
                        startup?.record(.curves)
                        let percent = Int((update.demand * 100).rounded())
                        if !update.owned { status = "Below Start · macOS manages cooling" }
                        else if update.cooling || update.driver == nil {
                            status = "Cooling down · \(percent)% demand · Breeze"
                        } else {
                            status = "\(update.driver?.rawValue ?? "Adaptive") · \(percent)% demand · Breeze"
                        }
                    }
                }
            } catch { stop("Invalid helper reply."); return }
        }
        if now.timeIntervalSince(sent) < (mode == .system ? 1.95 : 0.95) { return }
        if (mode == .full || mode == .test) && deadline == .distantFuture {
            deadline = now.addingTimeInterval(mode == .test ? 15 : 60)
        }
        requested = mode
        guard let data = try? JSONEncoder().encode(Request(mode, settings(), includeOther: includeOther())),
              data.withUnsafeBytes({ send(client, $0.baseAddress, data.count, 0) }) == data.count else {
            stop("Control connection lost.")
            return
        }
        pending = now
        sent = now
    }

    func stop(_ reason: String = "") {
        guard process != nil else { return }
        if !reason.isEmpty { stopReason = reason }
        if client < 0 && process?.isRunning == true { process?.terminate() }
        busy = true
        active = false
        status = "Returning control to macOS…"
        disconnect()
    }

    private func disconnect() {
        buffer = ResponseBuffer()
        timer?.invalidate()
        timer = nil
        if client >= 0 { close(client); client = -1 }
        if listener >= 0 { close(listener); listener = -1; unlink(socketPath) }
        pending = nil
        sent = .distantPast
    }

    private func cleanup() {
        disconnect()
        process = nil
        connected = false
        active = false
        busy = false
        mode = .system
    }
}
