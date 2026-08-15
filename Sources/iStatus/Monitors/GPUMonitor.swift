import Foundation
import IOKit
import Metal

struct GPUUsage {
    var name: String = "GPU"
    var coreCount: Int = 0
    var utilisation: Double = 0
    var rendererUtilisation: Double = 0
    var tilerUtilisation: Double = 0
    var allocatedMemory: UInt64 = 0
    var inUseMemory: UInt64 = 0
    var maxMemory: UInt64 = 0
    var isUnifiedMemory: Bool = true
}

/// GPU load and memory, read from the accelerator's performance statistics.
final class GPUMonitor {
    private let device = MTLCreateSystemDefaultDevice()
    private var staticInfo: (name: String, cores: Int, unified: Bool, maxMemory: UInt64)?

    init() { staticInfo = Self.readStaticInfo(device: device) }

    func sample() -> GPUUsage {
        var usage = GPUUsage()
        if let info = staticInfo {
            usage.name = info.name
            usage.coreCount = info.cores
            usage.isUnifiedMemory = info.unified
            usage.maxMemory = info.maxMemory
        }

        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == kIOReturnSuccess else {
            return usage
        }
        defer { IOObjectRelease(iterator) }

        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            var unmanaged: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(entry, &unmanaged, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                  let properties = unmanaged?.takeRetainedValue() as? [String: Any],
                  let statistics = properties["PerformanceStatistics"] as? [String: Any] else { continue }

            func number(_ key: String) -> Double? { (statistics[key] as? NSNumber)?.doubleValue }

            usage.utilisation = (number("Device Utilization %") ?? 0) / 100
            usage.rendererUtilisation = (number("Renderer Utilization %") ?? 0) / 100
            usage.tilerUtilisation = (number("Tiler Utilization %") ?? 0) / 100
            usage.allocatedMemory = UInt64(number("Alloc system memory") ?? 0)
            usage.inUseMemory = UInt64(number("In use system memory") ?? 0)
            break
        }
        return usage
    }

    private static func readStaticInfo(device: MTLDevice?) -> (String, Int, Bool, UInt64) {
        let name = device?.name ?? "GPU"
        let unified = device?.hasUnifiedMemory ?? true
        let maxMemory = UInt64(device?.recommendedMaxWorkingSetSize ?? 0)

        var cores = 0
        var iterator: io_iterator_t = 0
        for className in ["AGXAccelerator", "IOAccelerator"] {
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == kIOReturnSuccess else { continue }
            while case let entry = IOIteratorNext(iterator), entry != 0 {
                defer { IOObjectRelease(entry) }
                if let value = IORegistryEntrySearchCFProperty(
                    entry, kIOServicePlane, "gpu-core-count" as CFString, kCFAllocatorDefault,
                    IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
                ) as? NSNumber {
                    cores = value.intValue
                }
            }
            IOObjectRelease(iterator)
            if cores > 0 { break }
        }
        return (name, cores, unified, maxMemory)
    }
}
