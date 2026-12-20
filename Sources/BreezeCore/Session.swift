import Foundation

public enum Mode: String, CaseIterable, Codable {
    case system = "System", curves = "Curves", full = "Full blast", test = "Test"
}

public struct Request: Codable {
    public let mode: Mode
    public let settings: Settings
    public let includeOther: Bool
    public let stamp: Double
    public init(_ mode: Mode, _ settings: Settings, includeOther: Bool = false) {
        self.includeOther = includeOther
        self.mode = mode
        self.settings = settings
        stamp = Date().timeIntervalSince1970
    }
}

public func modelID() -> String {
    var size = 128
    var bytes = [CChar](repeating: 0, count: size)
    guard sysctlbyname("hw.model", &bytes, &size, nil, 0) == 0 else { return "" }
    return String(cString: bytes)
}

// A short-lived local connection. Verify both peer identities before any
// control packets are exchanged. No network listeners or persistent service.
public enum Channel {
    public static func open(_ path: String, server: Bool) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let size = MemoryLayout<sockaddr_un>.size
        addr.sun_len = UInt8(size)
        let pathBytes = Array(path.utf8) + [0]
        guard fd >= 0, fcntl(fd, F_SETFD, FD_CLOEXEC) == 0, !path.utf8.contains(0),
              pathBytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
            if fd >= 0 { close(fd) }
            throw ControlFault("Control socket unavailable")
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: pathBytes) }
        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                server ? bind(fd, $0, socklen_t(size)) : connect(fd, $0, socklen_t(size))
            }
        }
        guard result == 0, !server || listen(fd, 1) == 0 else {
            close(fd)
            throw ControlFault("Unable to open control channel")
        }
        return fd
    }

    public static func ready(_ fd: Int32, ms: Int32) -> Bool {
        var item = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        return poll(&item, 1, ms) == 1 && item.revents & Int16(POLLIN) != 0
    }

    public static func peerPID(_ fd: Int32) -> pid_t {
        var pid: pid_t = -1
        var len = socklen_t(MemoryLayout.size(ofValue: pid))
        return getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &len) == 0 ? pid : -1
    }
}
