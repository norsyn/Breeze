// Adapted from FanCurve by Thijs De Clerck. See LICENSE-FanCurve.
import Foundation
import IOKit

// Low-level access to the Apple System Management Controller (AppleSMC).

public enum SMCError: Error, CustomStringConvertible {
    case serviceNotFound
    case openFailed(kern_return_t)
    case callFailed(kern_return_t, UInt8)
    case keyNotFound(String)

    public var description: String {
        switch self {
        case .serviceNotFound: return "AppleSMC service not found"
        case .openFailed(let r): return "IOServiceOpen failed (\(r))"
        case .callFailed(let r, let s): return "SMC call failed (kr=\(r), smc=\(s))"
        case .keyNotFound(let k): return "SMC key \(k) not found"
        }
    }
}

// Mirrors the C SMCKeyData_t struct used by the AppleSMC user client (80 bytes).
private struct SMCVersion { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0; var release: UInt16 = 0 }
private struct SMCPLimitData { var version: UInt16 = 0, length: UInt16 = 0; var cpuPLimit: UInt32 = 0, gpuPLimit: UInt32 = 0, memPLimit: UInt32 = 0 }
private struct SMCKeyInfo { var dataSize: UInt32 = 0, dataType: UInt32 = 0; var dataAttributes: UInt8 = 0; var _pad: (UInt8, UInt8, UInt8) = (0, 0, 0) } // pad to C size (12)
private typealias SMCBytes = (
    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
)
private struct SMCKeyData {
    var key: UInt32 = 0
    var vers = SMCVersion()
    var pLimitData = SMCPLimitData()
    var keyInfo = SMCKeyInfo()
    var result: UInt8 = 0
    var status: UInt8 = 0
    var data8: UInt8 = 0
    var data32: UInt32 = 0
    var bytes: SMCBytes = (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)
}

private enum Cmd: UInt8 { case readBytes = 5, writeBytes = 6, keyFromIndex = 8, keyInfo = 9 }
private let kSMCHandleYPCEvent: UInt32 = 2

public struct SMCValue {
    public let key: String
    public let type: String
    public let bytes: [UInt8]

    /// Numeric interpretation of the common SMC data types.
    public var double: Double? {
        switch type {
        case "flt ": guard bytes.count >= 4 else { return nil }
            return Double(Float(bitPattern: UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24))
        case "ui8 ": return bytes.first.map(Double.init)
        case "ui16": guard bytes.count >= 2 else { return nil }; return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
        case "ui32": guard bytes.count >= 4 else { return nil }
            return Double(UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3]))
        case "sp78": guard bytes.count >= 2 else { return nil }; return Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256
        case "fpe2": guard bytes.count >= 2 else { return nil }; return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4
        default: return nil
        }
    }
}

private func fourCC(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
private func fourCCString(_ v: UInt32) -> String {
    String(bytes: [24, 16, 8, 0].map { UInt8((v >> $0) & 0xff) }, encoding: .ascii) ?? "????"
}

public final class SMC {
    private var conn: io_connect_t = 0
    private var infoCache: [String: SMCKeyInfo] = [:]
    private let lock = NSLock()

    public init() throws {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { throw SMCError.serviceNotFound }
        defer { IOObjectRelease(service) }
        let r = IOServiceOpen(service, mach_task_self_, 0, &conn)
        guard r == kIOReturnSuccess else { throw SMCError.openFailed(r) }
    }

    deinit { IOServiceClose(conn) }

    private func call(_ input: inout SMCKeyData) throws -> SMCKeyData {
        var output = SMCKeyData()
        var outSize = MemoryLayout<SMCKeyData>.stride
        let r = IOConnectCallStructMethod(conn, kSMCHandleYPCEvent, &input, MemoryLayout<SMCKeyData>.stride, &output, &outSize)
        guard r == kIOReturnSuccess, output.result == 0 else { throw SMCError.callFailed(r, output.result) }
        return output
    }

    private func info(_ key: String) throws -> SMCKeyInfo {
        if let i = infoCache[key] { return i }
        var input = SMCKeyData()
        input.key = fourCC(key)
        input.data8 = Cmd.keyInfo.rawValue
        do {
            let out = try call(&input)
            infoCache[key] = out.keyInfo
            return out.keyInfo
        } catch { throw SMCError.keyNotFound(key) }
    }

    public func read(_ key: String) throws -> SMCValue {
        lock.lock(); defer { lock.unlock() }
        let i = try info(key)
        var input = SMCKeyData()
        input.key = fourCC(key)
        input.keyInfo.dataSize = i.dataSize
        input.data8 = Cmd.readBytes.rawValue
        let out = try call(&input)
        let bytes = withUnsafeBytes(of: out.bytes) { Array($0.prefix(Int(i.dataSize))) }
        return SMCValue(key: key, type: fourCCString(i.dataType), bytes: bytes)
    }

    public func readDouble(_ key: String) -> Double? { (try? read(key))?.double }


    public func key(at index: Int) -> String? {
        lock.lock(); defer { lock.unlock() }
        var input = SMCKeyData()
        input.data8 = Cmd.keyFromIndex.rawValue
        input.data32 = UInt32(index)
        return (try? call(&input)).map { fourCCString($0.key) }
    }

    public func allKeys() -> [String] {
        guard let count = readDouble("#KEY"), (1...65536).contains(count) else { return [] }
        return (0..<Int(count)).compactMap { key(at: $0) }
    }
}

// The only writes allowed are the matching model’s fan mode and target keys.
extension SMC {
    public func setFan(_ index: Int, target: Int?, timedProbe: Bool = false) throws {
        guard geteuid() == 0, let hardware = Hardware.current, hardware.limits.indices.contains(index) else { throw ControlFault("Helper authorization required") }
        let mode = hardware.modeKey(index)
        if let target {
            guard let low = readDouble("F\(index)Mn"), let high = readDouble("F\(index)Mx"),
                  readDouble("FNum") == Double(hardware.limits.count),
                  low == hardware.limits[index].lowerBound, high == hardware.limits[index].upperBound,
                  hardware.limits[index].contains(Double(target)) else {
                throw ControlFault("RPM outside fan range")
            }
            guard let state = readDouble(mode), state == 0 || state == 1 else { throw ControlFault("Unknown fan mode") }
            if state == 0 {
                try send(mode, "ui8 ", [1])
                if hardware == .mini && !MiniMode.confirm(manual: true, read: { self.readDouble(mode) }, pause: { MiniMode.wait(milliseconds: 50) }) {
                    throw ControlFault("Manual mode did not settle")
                }
            }
            guard readDouble(mode) == 1 else { throw ControlFault("Manual mode refused") }
            let bytes = withUnsafeBytes(of: Float(target).bitPattern.littleEndian) { Array($0) }
            try send("F\(index)Tg", "flt ", bytes)
            // The timed probe checks real tachometers over its bounded run.
            // For continuous operation give the SMC a short settling window.
            if !timedProbe {
                for _ in 0..<(hardware == .mini ? 40 : 20) {
                    if let result = readDouble("F\(index)Tg"), abs(result - Double(target)) <= 2 { return }
                    if hardware == .mini { MiniMode.wait(milliseconds: 25) } else { usleep(25_000) }
                }
                throw ControlFault("Fan \(index + 1) refused its target")
            }
        } else {
            try send(mode, "ui8 ", [0])
            guard readDouble(mode) == 0 else { throw ControlFault("Automatic mode not confirmed") }
        }
    }

    private func send(_ key: String, _ type: String, _ bytes: [UInt8]) throws {
        lock.lock(); defer { lock.unlock() }
        let i = try info(key)
        guard i.dataType == fourCC(type), i.dataSize == bytes.count else { throw ControlFault("Unexpected SMC key type") }
        var input = SMCKeyData()
        input.key = fourCC(key)
        input.keyInfo.dataSize = i.dataSize
        input.data8 = Cmd.writeBytes.rawValue
        withUnsafeMutableBytes(of: &input.bytes) { $0.copyBytes(from: bytes) }
        _ = try call(&input)
    }
}
