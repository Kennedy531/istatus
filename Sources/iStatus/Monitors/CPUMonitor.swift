import Foundation

struct CPUUsage {
    var system: Double = 0
    var user: Double = 0
    var idle: Double = 0
    var niceValue: Double = 0
    var perCore: [Double] = []
    var loadAverage: (one: Double, five: Double, fifteen: Double) = (0, 0, 0)

    var total: Double { (system + user + niceValue).clamped(to: 0...1) }
}

/// Per-core CPU utilisation, derived from tick deltas between two samples.
final class CPUMonitor {
    private var previousTicks: [[UInt32]] = []
    private let coreCount: Int

    init() {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        if host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
           let info {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        coreCount = Int(count)
    }

    func sample() -> CPUUsage {
        var usage = CPUUsage()
        usage.loadAverage = Self.loadAverage()

        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return usage }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }

        let states = Int(CPU_STATE_MAX)
        var current: [[UInt32]] = []
        current.reserveCapacity(Int(count))
        for core in 0..<Int(count) {
            var ticks = [UInt32](repeating: 0, count: states)
            for state in 0..<states {
                ticks[state] = UInt32(bitPattern: info[core * states + state])
            }
            current.append(ticks)
        }

        // The first sample has no baseline to diff against.
        guard previousTicks.count == current.count else {
            previousTicks = current
            usage.perCore = Array(repeating: 0, count: current.count)
            return usage
        }

        var totals = (user: 0.0, system: 0.0, idle: 0.0, nice: 0.0)
        var perCore: [Double] = []
        perCore.reserveCapacity(current.count)

        for core in 0..<current.count {
            let user = Double(current[core][Int(CPU_STATE_USER)] &- previousTicks[core][Int(CPU_STATE_USER)])
            let system = Double(current[core][Int(CPU_STATE_SYSTEM)] &- previousTicks[core][Int(CPU_STATE_SYSTEM)])
            let idle = Double(current[core][Int(CPU_STATE_IDLE)] &- previousTicks[core][Int(CPU_STATE_IDLE)])
            let nice = Double(current[core][Int(CPU_STATE_NICE)] &- previousTicks[core][Int(CPU_STATE_NICE)])
            let sum = user + system + idle + nice

            perCore.append(sum > 0 ? ((user + system + nice) / sum).clamped(to: 0...1) : 0)
            totals.user += user; totals.system += system; totals.idle += idle; totals.nice += nice
        }

        previousTicks = current
        let grand = totals.user + totals.system + totals.idle + totals.nice
        if grand > 0 {
            usage.user = totals.user / grand
            usage.system = totals.system / grand
            usage.idle = totals.idle / grand
            usage.niceValue = totals.nice / grand
        }
        usage.perCore = perCore
        return usage
    }

    private static func loadAverage() -> (Double, Double, Double) {
        var loads = [Double](repeating: 0, count: 3)
        guard getloadavg(&loads, 3) == 3 else { return (0, 0, 0) }
        return (loads[0], loads[1], loads[2])
    }
}
