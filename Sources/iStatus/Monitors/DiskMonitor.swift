import Foundation
import IOKit
import IOKit.storage

struct DiskUsage {
    var name: String = "Macintosh HD"
    var total: UInt64 = 0
    var free: UInt64 = 0
    var readRate: Double = 0      // bytes/sec
    var writeRate: Double = 0     // bytes/sec
    var totalRead: UInt64 = 0
    var totalWritten: UInt64 = 0

    var used: UInt64 { total > free ? total - free : 0 }
    var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

/// Boot-volume capacity plus block-device throughput.
final class DiskMonitor {
    private var previousRead: UInt64 = 0
    private var previousWritten: UInt64 = 0
    private var previousTime: CFAbsoluteTime = 0

    func sample() -> DiskUsage {
        var usage = DiskUsage()

        let url = URL(fileURLWithPath: "/")
        if let values = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeNameKey,
        ]) {
            usage.name = values.volumeName ?? "Macintosh HD"
            usage.total = UInt64(values.volumeTotalCapacity ?? 0)
            usage.free = UInt64(values.volumeAvailableCapacityForImportantUsage ?? 0)
        }

        let (read, written) = Self.blockStorageTotals()
        usage.totalRead = read
        usage.totalWritten = written

        let now = CFAbsoluteTimeGetCurrent()
        if previousTime > 0, now > previousTime {
            let elapsed = now - previousTime
            usage.readRate = Double(read &- min(read, previousRead)) / elapsed
            usage.writeRate = Double(written &- min(written, previousWritten)) / elapsed
        }
        previousRead = read
        previousWritten = written
        previousTime = now

        return usage
    }

    /// Sums lifetime byte counters across every block storage driver.
    private static func blockStorageTotals() -> (read: UInt64, written: UInt64) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == kIOReturnSuccess else {
            return (0, 0)
        }
        defer { IOObjectRelease(iterator) }

        var read: UInt64 = 0
        var written: UInt64 = 0
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            guard let statistics = IORegistryEntryCreateCFProperty(
                entry, kIOBlockStorageDriverStatisticsKey as CFString, kCFAllocatorDefault, 0
            )?.takeRetainedValue() as? [String: Any] else { continue }

            read &+= (statistics[kIOBlockStorageDriverStatisticsBytesReadKey] as? NSNumber)?.uint64Value ?? 0
            written &+= (statistics[kIOBlockStorageDriverStatisticsBytesWrittenKey] as? NSNumber)?.uint64Value ?? 0
        }
        return (read, written)
    }
}
