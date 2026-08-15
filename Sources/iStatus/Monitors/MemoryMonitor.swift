import Foundation

struct MemoryUsage {
    var total: UInt64 = 0
    var app: UInt64 = 0
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    var cached: UInt64 = 0
    var free: UInt64 = 0
    var swapUsed: UInt64 = 0
    var swapTotal: UInt64 = 0
    var pressure: Double = 0

    /// What Activity Monitor calls "Memory Used": app + wired + compressed.
    var used: UInt64 { app &+ wired &+ compressed }
    var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    enum PressureLevel: String {
        case normal = "Normal", warning = "Warning", critical = "Critical"
    }

    var pressureLevel: PressureLevel {
        switch pressure {
        case ..<0.60: return .normal
        case ..<0.85: return .warning
        default: return .critical
        }
    }
}

final class MemoryMonitor {
    private let pageSize: UInt64 = {
        var size: vm_size_t = 0
        host_page_size(mach_host_self(), &size)
        return UInt64(size)
    }()

    private let totalMemory: UInt64 = {
        var value: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &value, &size, nil, 0)
        return value
    }()

    func sample() -> MemoryUsage {
        var usage = MemoryUsage()
        usage.total = totalMemory

        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return usage }

        let page = pageSize
        // "App memory" is anonymous pages that aren't purgeable, matching
        // Activity Monitor's breakdown.
        let internalPages = UInt64(stats.internal_page_count)
        let purgeable = UInt64(stats.purgeable_count)
        usage.app = (internalPages > purgeable ? internalPages - purgeable : 0) &* page
        usage.wired = UInt64(stats.wire_count) &* page
        usage.compressed = UInt64(stats.compressor_page_count) &* page
        usage.cached = UInt64(stats.external_page_count) &* page
        usage.free = UInt64(stats.free_count &- stats.speculative_count) &* page

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            usage.swapUsed = swap.xsu_used
            usage.swapTotal = swap.xsu_total
        }

        usage.pressure = Self.pressure(stats: stats, total: totalMemory, pageSize: page)
        return usage
    }

    /// Approximates Activity Monitor's pressure graph.
    ///
    /// The kernel's own value (`kern.memorystatus_vm_pressure_level`) is only
    /// three coarse steps, so this blends it with the wired+compressed share
    /// to get something that moves smoothly.
    private static func pressure(stats: vm_statistics64_data_t, total: UInt64, pageSize: UInt64) -> Double {
        guard total > 0 else { return 0 }
        let irreclaimable = (UInt64(stats.wire_count) &+ UInt64(stats.compressor_page_count)) &* pageSize
        let share = Double(irreclaimable) / Double(total)

        var level: Int32 = 1
        var size = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)

        switch level {
        case 2: return max(0.62, min(share, 0.84))   // warning
        case 4: return max(0.87, min(share, 1.0))    // critical
        default: return min(share, 0.59)             // normal
        }
    }
}
