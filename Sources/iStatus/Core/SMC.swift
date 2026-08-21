import Foundation
import IOKit

/// Minimal client for Apple's System Management Controller.
///
/// The SMC is the authoritative source for fan RPM, power rails and the
/// per-core die sensors on Apple silicon. The regular app process only reads;
/// writes are used exclusively by the root fan-control worker.
final class SMC {
    static let shared = SMC()

    private var connection: io_connect_t = 0
    private let lock = NSLock()
    private var infoCache: [String: KeyInfo] = [:]

    private init() { open() }
    deinit { close() }

    // MARK: - Wire format

    private struct Version { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0; var release: UInt16 = 0 }
    private struct PLimitData { var version: UInt16 = 0, length: UInt16 = 0; var cpuPLimit: UInt32 = 0, gpuPLimit: UInt32 = 0, memPLimit: UInt32 = 0 }

    struct KeyInfo { var dataSize: UInt32 = 0; var dataType: UInt32 = 0; var dataAttributes: UInt8 = 0 }

    private struct KeyData {
        var key: UInt32 = 0
        var vers = Version()
        var pLimitData = PLimitData()
        var keyInfo = KeyInfo()
        var padding: UInt16 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) =
            (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
             0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    }

    private enum Selector: UInt8 {
        case readKey = 5
        case writeKey = 6
        case keyFromIndex = 8
        case keyInfo = 9
    }

    // MARK: - Connection

    private func open() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        IOServiceOpen(service, mach_task_self_, 0, &connection)
    }

    private func close() {
        if connection != 0 { IOServiceClose(connection); connection = 0 }
    }

    var isAvailable: Bool { connection != 0 }

    // MARK: - Primitives

    private func call(_ input: inout KeyData, _ output: inout KeyData) -> Bool {
        guard connection != 0 else { return false }
        var outSize = MemoryLayout<KeyData>.stride
        let kr = IOConnectCallStructMethod(connection, 2, &input, MemoryLayout<KeyData>.stride, &output, &outSize)
        return kr == kIOReturnSuccess && output.result == 0
    }

    private func info(for key: String) -> KeyInfo? {
        if let cached = infoCache[key] { return cached }
        var input = KeyData(); var output = KeyData()
        input.key = Self.fourCC(key)
        input.data8 = Selector.keyInfo.rawValue
        guard call(&input, &output) else { return nil }
        infoCache[key] = output.keyInfo
        return output.keyInfo
    }

    /// Reads a key and decodes it according to the type the SMC reports.
    func read(_ key: String) -> Double? {
        lock.lock(); defer { lock.unlock() }
        guard let keyInfo = info(for: key) else { return nil }

        var input = KeyData(); var output = KeyData()
        input.key = Self.fourCC(key)
        input.keyInfo = keyInfo
        input.data8 = Selector.readKey.rawValue
        guard call(&input, &output) else { return nil }

        var raw = [UInt8](repeating: 0, count: 32)
        withUnsafeBytes(of: output.bytes) { buf in
            for i in 0..<min(32, Int(keyInfo.dataSize)) { raw[i] = buf[i] }
        }
        return Self.decode(raw, type: Self.string(from: keyInfo.dataType))
    }

    /// Writes a numeric SMC key using the type reported by the controller.
    /// Fan keys reject this from the normal app process; callers must run as
    /// root and should always arrange to restore automatic control on exit.
    func write(_ key: String, value: Double) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let keyInfo = info(for: key),
              let raw = Self.encode(value, type: Self.string(from: keyInfo.dataType),
                                    size: Int(keyInfo.dataSize)) else { return false }

        var input = KeyData(); var output = KeyData()
        input.key = Self.fourCC(key)
        input.keyInfo = keyInfo
        input.data8 = Selector.writeKey.rawValue
        withUnsafeMutableBytes(of: &input.bytes) { destination in
            raw.withUnsafeBytes { source in
                destination.copyBytes(from: source.prefix(min(destination.count, source.count)))
            }
        }
        return call(&input, &output)
    }

    /// Every key name the controller exposes. Used by the sensor discovery pass.
    func allKeys() -> [String] {
        lock.lock(); defer { lock.unlock() }
        guard let countValue = readLocked("#KEY") else { return [] }
        let count = Int(countValue)
        guard count > 0, count < 8192 else { return [] }

        var keys: [String] = []
        keys.reserveCapacity(count)
        for index in 0..<count {
            var input = KeyData(); var output = KeyData()
            input.data8 = Selector.keyFromIndex.rawValue
            input.data32 = UInt32(index)
            guard call(&input, &output) else { continue }
            let name = Self.string(from: output.key)
            if !name.isEmpty { keys.append(name) }
        }
        return keys
    }

    private func readLocked(_ key: String) -> Double? {
        guard let keyInfo = info(for: key) else { return nil }
        var input = KeyData(); var output = KeyData()
        input.key = Self.fourCC(key)
        input.keyInfo = keyInfo
        input.data8 = Selector.readKey.rawValue
        guard call(&input, &output) else { return nil }
        var raw = [UInt8](repeating: 0, count: 32)
        withUnsafeBytes(of: output.bytes) { buf in
            for i in 0..<min(32, Int(keyInfo.dataSize)) { raw[i] = buf[i] }
        }
        return Self.decode(raw, type: Self.string(from: keyInfo.dataType))
    }

    // MARK: - Decoding

    private static func decode(_ bytes: [UInt8], type: String) -> Double? {
        switch type {
        case "flt ":
            return Double(bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
        case "ioft":
            // 8-byte fixed point, 1/65536 units.
            let v = bytes.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }
            return Double(v) / 65536.0
        case "ui8 ", "ui8", "flag":
            return Double(bytes[0])
        case "si8 ", "si8":
            return Double(Int8(bitPattern: bytes[0]))
        case "ui16":
            return Double(unsignedInt(bytes, 2))
        case "ui32":
            return Double(unsignedInt(bytes, 4))
        case "si16":
            return Double(Int16(bitPattern: UInt16(truncatingIfNeeded: unsignedInt(bytes, 2))))
        case "si32":
            return Double(Int32(bitPattern: UInt32(truncatingIfNeeded: unsignedInt(bytes, 4))))
        case "sp78":
            let v = Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
            return Double(v) / 256.0
        case "fp88":
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 256.0
        case "fpe2":
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4.0
        default:
            return nil
        }
    }

    private static func encode(_ value: Double, type: String, size: Int) -> [UInt8]? {
        guard value.isFinite, size > 0, size <= 32 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)

        switch type {
        case "flt ":
            guard size >= MemoryLayout<Float>.size else { return nil }
            var encoded = Float(value)
            withUnsafeBytes(of: &encoded) { source in
                bytes.replaceSubrange(0..<MemoryLayout<Float>.size,
                                      with: source.prefix(MemoryLayout<Float>.size))
            }
        case "fpe2":
            guard size >= 2 else { return nil }
            let encoded = UInt16(clamping: Int(value.rounded() * 4))
            bytes[0] = UInt8(encoded >> 8)
            bytes[1] = UInt8(encoded & 0xff)
        case "ui8 ", "ui8", "flag":
            bytes[0] = UInt8(clamping: Int(value.rounded()))
        case "ui16":
            guard size >= 2 else { return nil }
            let encoded = UInt16(clamping: Int(value.rounded()))
            bytes[0] = UInt8(encoded >> 8)
            bytes[1] = UInt8(encoded & 0xff)
        case "ui32":
            guard size >= 4 else { return nil }
            let encoded = UInt32(clamping: Int(value.rounded()))
            bytes[0] = UInt8(encoded >> 24)
            bytes[1] = UInt8(encoded >> 16 & 0xff)
            bytes[2] = UInt8(encoded >> 8 & 0xff)
            bytes[3] = UInt8(encoded & 0xff)
        default:
            return nil
        }
        return bytes
    }

    /// SMC integers arrive big-endian on both Intel and Apple silicon.
    ///
    /// A handful of battery gas-gauge keys mirror the little-endian smart
    /// battery format instead, but this app reads battery state from
    /// `AppleSmartBattery` rather than those keys.
    private static func unsignedInt(_ bytes: [UInt8], _ width: Int) -> UInt64 {
        var value: UInt64 = 0
        for i in 0..<width { value = value << 8 | UInt64(bytes[i]) }
        return value
    }

    private static func fourCC(_ s: String) -> UInt32 {
        var result: UInt32 = 0
        for byte in s.utf8.prefix(4) { result = result << 8 | UInt32(byte) }
        return result
    }

    private static func string(from value: UInt32) -> String {
        let bytes = [UInt8(value >> 24 & 0xff), UInt8(value >> 16 & 0xff),
                     UInt8(value >> 8 & 0xff), UInt8(value & 0xff)]
        return String(bytes: bytes.filter { $0 >= 32 && $0 < 127 }, encoding: .ascii) ?? ""
    }
}
