import Foundation
import BreezeCore

// The client supplies only a session UUID. Its PID and UID come from XPC.
// The worker independently checks the PID of the local socket server.
private final class Session: NSObject, FanSession {
    let pid: pid_t
    init(pid: pid_t) { self.pid = pid }

    func begin(_ identifier: String, reply: @escaping (Bool, String) -> Void) {
        guard let path = FanService.sessionPath(identifier) else { reply(false, "Invalid session"); return }
        let supervisor = Process()
        supervisor.executableURL = URL(fileURLWithPath: FanService.executable)
        supervisor.arguments = [path, String(pid)]
        let output = Pipe()
        supervisor.standardOutput = output
        supervisor.standardError = output
        supervisor.terminationHandler = { task in
            let data = output.fileHandleForReading.readDataToEndOfFile()
            reply(task.terminationStatus == 0, String(decoding: data, as: UTF8.self))
        }
        do { try supervisor.run() }
        catch { reply(false, "Could not start fan supervisor") }
    }
}

private final class Broker: NSObject, NSXPCListenerDelegate {
    let owner: uid_t
    init(owner: uid_t) { self.owner = owner }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard FanService.allows(connection.effectiveUserIdentifier, owner: owner, pid: connection.processIdentifier) else { return false }
        connection.exportedInterface = NSXPCInterface(with: FanSession.self)
        connection.exportedObject = Session(pid: connection.processIdentifier)
        connection.resume()
        return true
    }
}

func serve(owner: String, hash: String) throws {
    guard let uid = uid_t(owner), let requirement = FanService.requirement(hash),
          FanService.allows(uid, owner: uid, pid: getpid()) else { throw ControlFault("Invalid service identity") }
    let broker = Broker(owner: uid)
    let listener = NSXPCListener(machServiceName: FanService.label)
    listener.setConnectionCodeSigningRequirement(requirement)
    listener.delegate = broker
    listener.resume()
    withExtendedLifetime((broker, listener)) { dispatchMain() }
}
