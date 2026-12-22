import Foundation
import Security
import BreezeCore

enum AutomaticAccess {
    static let app = "/Applications/Breeze.app"
    static let helper = app + "/Contents/Helpers/BreezeHelper"

    static var installed: Bool {
        FileManager.default.fileExists(atPath: FanService.plist)
    }

    static func identity(_ path: String) throws -> String {
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess,
              let code, SecCodeCopySigningInformation(code, [], &info) == errSecSuccess, let info,
              let bytes = (info as NSDictionary)[kSecCodeInfoUnique] as? Data, bytes.count == 20 else {
            throw ControlFault("Unable to verify the local signature")
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    // Use the currently installed, verified app's identity. All interpolated
    // values are fixed paths, numeric UIDs or hex digests. No user input.
    static func script(enable: Bool) throws -> String {
        let label = FanService.label
        let binary = FanService.executable
        let plist = FanService.plist
        let preflight = """
        set -eu
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin
        umask 077
        if test -e /private/var/run/io.github.norsyn.breeze.lock; then
          echo 'End the active Breeze session first.' >&2
          exit 1
        fi

        """
        if !enable {
            return preflight + """
            if /bin/launchctl print system/\(label) >/dev/null 2>&1; then
              /bin/launchctl bootout system/\(label)
            fi
            /bin/rm -f '\(plist)' '\(binary)'
            """
        }
        guard Bundle.main.bundlePath == app, Hardware.current != nil,
              let data = FileManager.default.contents(atPath: helper) else { throw ControlFault("Install Breeze in Applications first.") }
        let digest = try Controller.verifiedHelper(data)
        let hash = try identity(app)
        let uid = getuid()
        guard FanService.allows(uid, owner: uid, pid: getpid()) else { throw ControlFault("Invalid user account") }
        return preflight + """
        test ! -e '\(plist)' && test ! -e '\(binary)' || { echo 'Remove the previous Breeze service first.' >&2; exit 1; }
        d=$(/usr/bin/mktemp -d /private/var/tmp/breeze-setup.XXXXXXXX)
        trap '/bin/rm -f "$d/helper" "$d/service.plist"; /bin/rmdir "$d"' EXIT
        /bin/cp '\(helper)' "$d/helper"
        test "$(/usr/bin/shasum -a 256 "$d/helper" | /usr/bin/cut -d ' ' -f 1)" = '\(digest)'
        /usr/bin/codesign --verify --strict "$d/helper"
        /usr/bin/codesign --verify --deep --strict -R='cdhash H"\(hash)"' '\(app)'
        /bin/cat > "$d/service.plist" <<'PLIST'
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
        <key>Label</key><string>\(label)</string>
        <key>ProgramArguments</key><array>
        <string>\(binary)</string><string>serve</string><string>\(uid)</string><string>\(hash)</string>
        </array>
        <key>MachServices</key><dict><key>\(label)</key><true/></dict>
        <key>AbandonProcessGroup</key><true/>
        <key>AssociatedBundleIdentifiers</key><array><string>io.github.norsyn.Breeze</string></array>
        </dict></plist>
        PLIST
        /usr/bin/plutil -lint "$d/service.plist"
        /usr/bin/install -o root -g wheel -m 755 "$d/helper" '\(binary)'
        if ! /usr/bin/install -o root -g wheel -m 644 "$d/service.plist" '\(plist)' ||
           ! /bin/launchctl bootstrap system '\(plist)'; then
            /bin/rm -f '\(binary)' '\(plist)'
            exit 1
        fi
        """
    }

    static func configure(_ enable: Bool, completion: @escaping (String?) -> Void) throws {
        let script = try script(enable: enable)
        let task = Process()
        let output = Pipe()
        let action = enable ? "install" : "remove"
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-e", "on run argv", "-e", "do shell script (item 1 of argv) with prompt \"Allow Breeze to \(action) the automatic fan control helper.\" with administrator privileges", "-e", "end run", script]
        task.standardOutput = output
        task.standardError = output
        task.terminationHandler = { task in
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            DispatchQueue.main.async {
                completion(task.terminationStatus == 0 && installed == enable ? nil :
                    (text.contains("(-128)") ? "Authorization canceled." : "Service setup failed. " + String(text.prefix(180))))
            }
        }
        try task.run()
    }
}
