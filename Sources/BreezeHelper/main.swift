import Foundation
import BreezeCore

func restore(_ smc: SMC, _ hardware: Hardware) -> Bool {
    if hardware == .mini {
        return MiniMode.confirm(manual: false, read: { smc.readDouble(hardware.modeKey(0)) },
                                pause: { MiniMode.wait(milliseconds: 50) }, release: { try? smc.setFan(0, target: nil) })
    }
    for _ in 0..<6 {
        for i in hardware.limits.indices where smc.readDouble(hardware.modeKey(i)) != 0 {
            try? smc.setFan(i, target: nil)
        }
        if hardware.limits.indices.allSatisfy({ smc.readDouble(hardware.modeKey($0)) == 0 }) { return true }
        usleep(100_000)
    }
    return false
}

func beat(_ flag: UInt8) throws {
    var value = flag
    guard write(STDOUT_FILENO, &value, 1) == 1 else { throw ControlFault("Watchdog disconnected") }
}

func work(_ path: String, pid: pid_t, hardware: Hardware) throws {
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
    let empty = Array(repeating: 0, count: hardware.limits.count)
    var prior = empty
    var lagSince: Double?
    var testSince: Double?
    var best = empty
    var lastSample = Date()
    var coverage = Coverage(hardware: hardware)
    defer {
        if owned && restore(smc, hardware) { try? beat(0) }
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
            if owned && !restore(smc, hardware) { throw ControlFault("Could not restore automatic mode") }
            owned = false
            try beat(0)
            prior = empty
            regulator = Regulator()
            // Idle approval cannot write. Require a fresh request to resume.
            let sample = reader.sample(includeOther: command.includeOther)
            guard hardware.matches(sample.fans, owned: false) else {
                throw ControlFault("Automatic mode unconfirmed")
            }
            lastSample = sample.time
            try reply(fd, Update(sample.forDisplay(detailed: command.includeOther), owned: false, regulator: regulator, demand: nil))
            continue
        }
        var frame = reader.sample(includeOther: command.includeOther)
        let thermal = ProcessInfo.processInfo.thermalState
        let decision = try coverage.decision(frame, owned: owned, previous: lastSample, thermal: thermal,
                                             mode: command.mode, now: now)
        lastSample = frame.time
        if owned {
            for fan in frame.fans {
                let i = fan.id
                guard smc.readDouble(hardware.modeKey(i)) == 1,
                      let target = smc.readDouble("F\(i)Tg"), let actual = fan.actual, let bounds = fan.limits,
                      (0...bounds.upperBound).contains(target) else { throw ControlFault("Invalid fan state") }
                if hardware == .mini {
                    guard actual <= bounds.upperBound * 1.05, abs(target - Double(prior[i])) <= 2 else {
                        throw ControlFault("Unexpected Mac mini speed or target")
                    }
                    if actual < target * 0.8 {
                        if let lagSince, now - lagSince > 10 { throw ControlFault("Fan did not reach target") }
                        lagSince = lagSince ?? now
                    } else { lagSince = nil }
                }
                if command.mode == .test {
                    guard now - began <= 17, actual <= bounds.upperBound * 1.05 else { throw ControlFault("Test limit exceeded") }
                } else if abs(target - Double(prior[i])) > 2 {
                    throw ControlFault("Another controller changed fan \(i+1)")
                }
                if now - began > 6 && actual < (hardware == .mini ? 800 : 1000) { throw ControlFault("Fan stalled") }
            }
        }
        if decision == .releaseToSystem {
            // Never regulate on incomplete data. Keep the watchdog armed until
            // automatic mode is confirmed, then require fresh complete frames.
            if owned {
                guard restore(smc, hardware) else { throw ControlFault("Could not restore automatic mode") }
                frame = reader.sample(includeOther: command.includeOther)
                guard hardware.matches(frame.fans, owned: false) else {
                    throw ControlFault("Automatic mode unconfirmed after GPU interruption")
                }
                owned = false
            }
            try beat(0)
            prior = empty
            regulator = Regulator()
            try reply(fd, Update(frame.forDisplay(detailed: command.includeOther), owned: false,
                                 regulator: regulator, demand: nil, waitingForGPU: true))
            continue
        }
        let demand = try regulator.step(frame.temperatures, now: now, settings: command.settings, hardware: hardware)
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
                let peaks = best.map(String.init).joined(separator: " / ")
                fputs("Measured peaks: \(peaks) RPM. ", stderr)
                guard hardware.verifiedPeaks(best) else { throw ControlFault("Full speed not verified") }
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
            lagSince = nil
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
                    try smc.setFan(fan.id, target: target, timedProbe: command.mode == .test && hardware == .notebook)
                    prior[fan.id] = target
                }
            }
        } else {
            if owned {
                guard restore(smc, hardware) else { throw ControlFault("Could not restore automatic mode") }
                prior = empty
                owned = false
                // The pre-release frame still reports manual. Publish only
                // fresh telemetry once automatic mode has been confirmed.
                if hardware == .mini {
                    frame = reader.sample(includeOther: command.includeOther)
                    guard hardware.matches(frame.fans, owned: false) else {
                        throw ControlFault("Automatic mode unconfirmed after cooldown")
                    }
                }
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
func supervise(_ args: [String], hardware: Hardware) throws {
    let smc = try SMC()
    let lock = open("/private/var/run/io.github.norsyn.breeze.lock", O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw ControlFault("Control session already in use") }
    defer { unlink("/private/var/run/io.github.norsyn.breeze.lock"); close(lock) }
    guard smc.readDouble("FNum") == Double(hardware.limits.count),
          hardware.limits.indices.allSatisfy({ smc.readDouble(hardware.modeKey($0)) == 0 }) else {
        throw ControlFault("Cooling must start in automatic mode")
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
    try watchdog.recover { restore(smc, hardware) }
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
    guard geteuid() == 0, let hardware = Hardware.current else { throw ControlFault("Unsupported hardware or missing authorization") }
    if args.count == 4, args[1] == "serve" { try serve(owner: args[2], hash: args[3]) }
    else if args.count == 3 { try supervise(args, hardware: hardware) }
    else if args.count == 4, args[1] == "worker", let pid = pid_t(args[3]), pid > 1 {
        try work(args[2], pid: pid, hardware: hardware)
    } else { throw ControlFault("Invalid invocation") }
} catch {
    fputs("\(error)\n", stderr)
    exit(1)
}
