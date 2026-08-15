import Foundation
import IOKit
import IOKit.ps

struct BatteryStatus {
    var isPresent: Bool = false
    var charge: Double = 0            // 0...1
    var isCharging: Bool = false
    var isPluggedIn: Bool = false
    var isFullyCharged: Bool = false
    var timeRemaining: Int?           // minutes
    var cycleCount: Int = 0
    var designCycleCount: Int = 0
    var health: Double = 0            // 0...1 of design capacity
    var condition: String = "—"
    var temperature: Double = 0       // °C
    var voltage: Double = 0           // V
    var amperage: Double = 0          // A, negative when discharging
    var currentCapacity: Int = 0      // mAh
    var maxCapacity: Int = 0          // mAh
    var designCapacity: Int = 0       // mAh
    var adapterWatts: Int = 0
    var adapterName: String?

    /// Instantaneous battery power flow in watts; positive means charging.
    var powerFlow: Double { voltage * amperage }
}

/// Battery charge, health and adapter details from the smart battery controller.
final class BatteryMonitor {
    func sample() -> BatteryStatus {
        var status = BatteryStatus()

        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return status }
        defer { IOObjectRelease(service) }

        var unmanaged: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0) == kIOReturnSuccess,
              let properties = unmanaged?.takeRetainedValue() as? [String: Any] else { return status }

        func int(_ key: String) -> Int? { (properties[key] as? NSNumber)?.intValue }
        func bool(_ key: String) -> Bool { (properties[key] as? NSNumber)?.boolValue ?? (properties[key] as? Bool ?? false) }

        status.isPresent = bool("BatteryInstalled")
        guard status.isPresent else { return status }

        status.isCharging = bool("IsCharging")
        status.isPluggedIn = bool("ExternalConnected")
        status.isFullyCharged = bool("FullyCharged")
        status.cycleCount = int("CycleCount") ?? 0
        status.designCycleCount = int("DesignCycleCount9C") ?? 1000
        status.currentCapacity = int("AppleRawCurrentCapacity") ?? int("CurrentCapacity") ?? 0
        status.maxCapacity = int("AppleRawMaxCapacity") ?? int("MaxCapacity") ?? 0
        status.designCapacity = int("DesignCapacity") ?? 0
        status.voltage = Double(int("Voltage") ?? 0) / 1000.0
        status.amperage = Double(int("Amperage") ?? 0) / 1000.0
        status.temperature = Double(int("Temperature") ?? 0) / 100.0

        if status.designCapacity > 0, status.maxCapacity > 0 {
            status.health = min(1.0, Double(status.maxCapacity) / Double(status.designCapacity))
        }

        // The percentage Apple shows is pre-computed and calibrated; prefer it.
        if let percent = int("CurrentCapacity"), let max = int("MaxCapacity"), max == 100 {
            status.charge = Double(percent) / 100.0
        } else if status.maxCapacity > 0 {
            status.charge = Double(status.currentCapacity) / Double(status.maxCapacity)
        }

        if let minutes = int("TimeRemaining"), minutes > 0, minutes < 60 * 24 {
            status.timeRemaining = minutes
        } else if let minutes = int(status.isCharging ? "AvgTimeToFull" : "AvgTimeToEmpty"),
                  minutes > 0, minutes < 60 * 24 {
            status.timeRemaining = minutes
        }

        if let adapter = properties["AdapterDetails"] as? [String: Any] {
            status.adapterWatts = (adapter["Watts"] as? NSNumber)?.intValue ?? 0
            status.adapterName = adapter["Name"] as? String ?? adapter["Description"] as? String
        }

        status.condition = Self.condition(properties: properties, health: status.health)
        return status
    }

    private static func condition(properties: [String: Any], health: Double) -> String {
        if let permanentFailure = properties["PermanentFailureStatus"] as? NSNumber, permanentFailure.intValue != 0 {
            return "Service Battery"
        }
        if let serviceFlag = properties["BatteryHealthCondition"] as? String, !serviceFlag.isEmpty {
            return serviceFlag
        }
        return health < 0.80 ? "Service Recommended" : "Normal"
    }
}
