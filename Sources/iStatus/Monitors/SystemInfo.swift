import Foundation
import IOKit

/// Facts about this Mac that never change while the app is running.
struct SystemInfo {
    let hostName: String
    let modelIdentifier: String
    let modelName: String
    let chip: String
    let totalCores: Int
    let performanceCores: Int
    let efficiencyCores: Int
    let physicalMemory: UInt64
    let osVersion: String
    let osBuild: String
    let bootTime: Date

    var uptime: TimeInterval { Date().timeIntervalSince(bootTime) }

    var coreSummary: String {
        guard performanceCores > 0, efficiencyCores > 0 else { return "\(totalCores)-core" }
        return "\(totalCores)-core (\(performanceCores)P + \(efficiencyCores)E)"
    }

    static let current: SystemInfo = {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return SystemInfo(
            hostName: Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
            modelIdentifier: sysctlString("hw.model"),
            modelName: marketingName(),
            chip: sysctlString("machdep.cpu.brand_string"),
            totalCores: sysctlInt("hw.logicalcpu") ?? 0,
            performanceCores: sysctlInt("hw.perflevel0.logicalcpu") ?? 0,
            efficiencyCores: sysctlInt("hw.perflevel1.logicalcpu") ?? 0,
            physicalMemory: UInt64(sysctlInt("hw.memsize") ?? 0),
            osVersion: "\(os.majorVersion).\(os.minorVersion)\(os.patchVersion > 0 ? ".\(os.patchVersion)" : "")",
            osBuild: sysctlString("kern.osversion"),
            bootTime: bootTime()
        )
    }()

    // MARK: - sysctl helpers

    private static func sysctlString(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "Unknown" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return "Unknown" }
        return String(cString: buffer)
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var value: Int = 0
        var size = MemoryLayout<Int>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return value
    }

    private static func bootTime() -> Date {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 else { return Date() }
        return Date(timeIntervalSince1970: Double(boot.tv_sec))
    }

    /// A readable family name, e.g. "MacBook Pro" from "MacBookPro18,3".
    ///
    /// Apple silicon has no `product-name` in the IO registry, so this splits
    /// the identifier at its first digit. Newer Macs use family-less
    /// identifiers ("Mac15,3"), which fall through to `system_profiler`.
    private static func marketingName() -> String {
        let identifier = sysctlString("hw.model")
        let family = identifier.prefix { !$0.isNumber }

        let names = [
            "MacBookPro": "MacBook Pro",
            "MacBookAir": "MacBook Air",
            "MacBook": "MacBook",
            "Macmini": "Mac mini",
            "MacStudio": "Mac Studio",
            "MacPro": "Mac Pro",
            "iMacPro": "iMac Pro",
            "iMac": "iMac",
        ]
        if let name = names[String(family)] { return name }
        return hardwareModelName() ?? identifier
    }

    /// Only reached on Macs whose identifier omits the family.
    private static func hardwareModelName() -> String? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        task.arguments = ["SPHardwareDataType", "-detailLevel", "mini"]

        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return nil }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()

        guard let output = String(data: data, encoding: .utf8) else { return nil }
        for line in output.split(separator: "\n") where line.contains("Model Name:") {
            return line.split(separator: ":", maxSplits: 1)[1].trimmingCharacters(in: .whitespaces)
        }
        return nil
    }
}
