import Foundation

@objc(BreezeFanSession) public protocol FanSession {
    func begin(_ identifier: String, reply: @escaping (Bool, String) -> Void)
}

public enum FanService {
    public static let label = "io.github.norsyn.Breeze.FanService"
    public static let executable = "/Library/PrivilegedHelperTools/" + label
    public static let plist = "/Library/LaunchDaemons/" + label + ".plist"

    public static func requirement(_ hash: String) -> String? {
        guard hash.utf8.count == 40, hash.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return "cdhash H\"\(hash)\""
    }

    public static func sessionPath(_ identifier: String) -> String? {
        guard UUID(uuidString: identifier)?.uuidString == identifier else { return nil }
        return "/tmp/breeze-" + identifier
    }

    public static func allows(_ uid: uid_t, owner: uid_t, pid: pid_t) -> Bool {
        owner != 0 && owner != uid_t.max && uid == owner && pid > 1
    }
}
