import Foundation
import BreezeCore

func restore(_ smc: SMC) -> Bool {
    for _ in 0..<6 {
        for i in 0...1 where smc.readDouble("F\(i)md") != 0 {
            try? smc.setFan(i, target: nil)
        }
        if (0...1).allSatisfy({ smc.readDouble("F\($0)md") == 0 }) { return true }
        usleep(100_000)
    }
    return false
}

func beat(_ flag: UInt8) throws {
    var value = flag
    guard write(STDOUT_FILENO, &value, 1) == 1 else { throw ControlFault("Watchdog disconnected") }
}

func work(_ path: String, pid: pid_t) throws {
    let fd = try Channel.open(path, server: false)
    defer { close(fd) }
    guard Channel.peerPID(fd) == pid else { throw ControlFault("Unknown session") }
    let smc = try SMC()
    let reader = try Monitor()
    var owned = false
    var began = 0.0
    var regulator = Regulator()
    var handoff = Handoff()
    var blast = BlastTimer()
    var prior = [0,0]
    var testSince: Double?
    var best = [0,0]
    var lastSample = Date()
    var coverage = Coverage()
    defer {
        if owned && restore(smc) { try? beat(0) }
    }
    while true {
        guard Channel.ready(fd, ms: 4000) else { throw ControlFault("Heartbeat lost") }
        var buffer = [UInt8](repeating: 0, count: 2048)
        let n = recv(fd, &buffer, buffer.count, 0)
        if n == 0 {
            if testSince != nil { throw ControlFault("Test interrupted") }
            return
        }
        guard n > 0, let command = try? JSONDecoder().decode(Request.self, from: Data(buffer.prefix(n))),
              abs(command.stamp - Date().timeIntervalSince1970) < 3, command.settings.valid else {
            throw ControlFault("Invalid or expired command")
        }
        if testSince != nil && command.mode != .test { throw ControlFault("Test interrupted") }
        let now = ProcessInfo.processInfo.systemUptime
        if blast.expired(command.mode, now: now) || command.mode == .system {
            if owned && !restore(smc) { throw ControlFault("Could not restore automatic mode") }
            owned = false
            try beat(0)
            prior = [0,0]
            regulator = Regulator()
            // Idle approval cannot write. Require a fresh request to resume.
            let sample = reader.sample(includeOther: command.includeOther)
            guard sample.fans.count == 2, sample.fans.allSatisfy({ $0.manual == false }) else {
                throw ControlFault("Automatic mode unconfirmed")
            }
            lastSample = sample.time
            try reply(fd, Update(sample.forDisplay(detailed: command.includeOther), owned: false, regulator: regulator, demand: nil))
            continue
        }
        let frame = reader.sample(includeOther: command.includeOther)
        let thermal = ProcessInfo.processInfo.thermalState
        try coverage.check(frame, owned: owned, previous: lastSample, thermal: thermal)
        lastSample = frame.time
        if owned {
            for fan in frame.fans {
                let i = fan.id
                guard smc.readDouble("F\(i)md") == 1,
                      let target = smc.readDouble("F\(i)Tg"), let actual = fan.actual, let bounds = fan.limits,
                      (0...bounds.upperBound).contains(target) else { throw ControlFault("Invalid fan state") }
                if command.mode == .test {
                    guard now - began <= 17, actual <= bounds.upperBound * 1.05 else { throw ControlFault("Test limit exceeded") }
                } else if abs(target - Double(prior[i])) > 2 {
                    throw ControlFault("Another controller changed fan \(i+1)")
                }
                if now - began > 6 && (fan.actual ?? 0) < 1000 { throw ControlFault("Fan stalled") }
            }
        }
        let demand = try regulator.step(frame.temperatures, now: now, settings: command.settings)
        let fraction: Double?
        switch command.mode {
        case .system: return
        case .curves: fraction = demand
        case .full:
            fraction = 1
        case .test:
            if testSince == nil { testSince = now }
            let elapsed = now - (testSince ?? now)
            if elapsed >= 5 {
                for f in frame.fans { best[f.id] = max(best[f.id], Int(f.actual ?? 0)) }
            }
            if elapsed >= 15 {
                fputs("Measured peaks: \(best[0]) / \(best[1]) RPM. ", stderr)
                guard best[0] >= 7560, best[1] >= 8164 else { throw ControlFault("Full speed not verified") }
                return
            }
            fraction = elapsed < 4 ? max(demand ?? 0, 0.25) : 1
        }
        if fraction != nil && !owned {
            let speeds = try frame.fans.map { fan -> Double in
                guard let target = smc.readDouble("F\(fan.id)Tg"), target.isFinite, target >= 0,
                      let actual = fan.actual else { throw ControlFault("Missing takeover RPM") }
                return max(actual, target)
            }
            handoff.begin(speeds, at: now)
            began = now
            owned = true
        }
        let targets = try owned ? handoff.targets(frame.fans, previous: prior, demand: fraction,
            cool: command.mode == .curves && regulator.belowStart && thermal == .nominal, now: now) : nil
        if let targets {
            try beat(1)
            for fan in frame.fans {
                let target = targets[fan.id]
                if prior[fan.id] != target {
                    try smc.setFan(fan.id, target: target, timedProbe: command.mode == .test)
                    prior[fan.id] = target
                }
            }
        } else {
            if owned {
                guard restore(smc) else { throw ControlFault("Could not restore automatic mode") }
                prior = [0,0]
                owned = false
            }
            try beat(0)
        }
        try reply(fd, Update(frame.forDisplay(detailed: command.includeOther), owned: owned, regulator: regulator, demand: fraction))
    }
}

func reply(_ fd: Int32, _ update: Update) throws {
    var data = try JSONEncoder().encode(update)
    data.append(10)
    try data.withUnsafeBytes { bytes in
        var offset = 0
        while offset < bytes.count {
            let n = write(fd, bytes.baseAddress?.advanced(by: offset), bytes.count - offset)
            guard n > 0 else { throw ControlFault("App disconnected") }
            offset += n
        }
    }
}

// Separate supervisor retains an SMC handle even if the worker crashes.
func supervise(_ args: [String]) throws {
    let smc = try SMC()
    let lock = open("/private/var/run/io.github.norsyn.breeze.lock", O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw ControlFault("Control session already in use") }
    defer { unlink("/private/var/run/io.github.norsyn.breeze.lock"); close(lock) }
    guard smc.readDouble("FNum") == 2, smc.readDouble("F0md") == 0, smc.readDouble("F1md") == 0 else {
        throw ControlFault("Both fans must start in automatic mode")
    }
    let pipe = Pipe()
    let child = Process()
    child.executableURL = URL(fileURLWithPath: args[0])
    child.arguments = ["worker", args[1], args[2]]
    let diagnostics = Pipe()
    child.standardError = diagnostics
    child.standardOutput = pipe
    try child.run()
    let fd = pipe.fileHandleForReading.fileDescriptor
    var watchdog = Watchdog()
    var timeout = false
    while true {
        var b: UInt8 = 0
        if !Channel.ready(fd, ms: 6000) {
            var end = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            if poll(&end, 1, 0) == 0 { timeout = true; kill(child.processIdentifier, SIGKILL) }
            break
        }
        if read(fd, &b, 1) != 1 { break }
        watchdog.heartbeat(b)
    }
    child.waitUntilExit()
    try watchdog.recover { restore(smc) }
    let detail = String(decoding: diagnostics.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    if timeout { throw ControlFault("Watchdog timeout. " + detail) }
    if child.terminationStatus != 0 {
        throw ControlFault("Worker \(child.terminationReason.rawValue)/\(child.terminationStatus): " + detail)
    }
    if !detail.isEmpty { print(detail) }
    print("Automatic mode restored")
}

signal(SIGPIPE, SIG_IGN)
do {
    let args = CommandLine.arguments
    guard geteuid() == 0, modelID() == "Mac17,13" else { throw ControlFault("Unsupported hardware or missing authorization") }
    if args.count == 3 { try supervise(args) }
    else if args.count == 4, args[1] == "worker", let pid = pid_t(args[3]), pid > 1 {
        try work(args[2], pid: pid)
    } else { throw ControlFault("Invalid invocation") }
} catch {
    fputs("\(error)\n", stderr)
    exit(1)
}
