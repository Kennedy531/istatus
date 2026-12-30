import Combine
import Foundation

/// Fixed-capacity ring of recent samples, for the sparklines.
struct History {
    private(set) var values: [Double] = []
    let capacity: Int

    init(capacity: Int = 60) { self.capacity = capacity }

    mutating func append(_ value: Double) {
        values.append(value)
        if values.count > capacity { values.removeFirst(values.count - capacity) }
    }

    var latest: Double { values.last ?? 0 }
    var peak: Double { values.max() ?? 0 }
    var average: Double { values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count) }
}

/// Owns every monitor and publishes one coherent snapshot on a timer.
///
/// Sampling is tiered: while the panel is closed only the readouts the menu
/// bar actually shows are refreshed, so an idle Mac stays idle.
@MainActor
final class SystemMonitor: ObservableObject {
    static let shared = SystemMonitor()

    @Published private(set) var cpu = CPUUsage()
    @Published private(set) var memory = MemoryUsage()
    @Published private(set) var gpu = GPUUsage()
    @Published private(set) var disk = DiskUsage()
    @Published private(set) var network = NetworkUsage()
    @Published private(set) var battery = BatteryStatus()
    @Published private(set) var fans: [SensorRegistry.Fan] = []
    @Published private(set) var sensors: [Sensor] = []

    @Published private(set) var cpuTemperature: (average: Double, peak: Double)?
    @Published private(set) var gpuTemperature: (average: Double, peak: Double)?
    @Published private(set) var systemPower: Double?

    @Published private(set) var cpuHistory = History()
    @Published private(set) var gpuHistory = History()
    @Published private(set) var memoryHistory = History()
    @Published private(set) var cpuTemperatureHistory = History()
    @Published private(set) var networkDownHistory = History()
    @Published private(set) var networkUpHistory = History()

    @Published private(set) var topByCPU: [ProcessInfo_] = []
    @Published private(set) var topByMemory: [ProcessInfo_] = []

    /// Increments once per completed sample, so observers can redraw exactly once.
    @Published private(set) var tick: Int = 0

    let info = SystemInfo.current

    private let cpuMonitor = CPUMonitor()
    private let memoryMonitor = MemoryMonitor()
    private let gpuMonitor = GPUMonitor()
    private let diskMonitor = DiskMonitor()
    private let networkMonitor = NetworkMonitor()
    private let batteryMonitor = BatteryMonitor()
    private let processMonitor = ProcessMonitor()
    private let registry = SensorRegistry.shared

    private var timer: Timer?
    private var cancellables = Set<AnyCancellable>()

    /// Which sensors the current menu bar layout needs. Depends only on
    /// preferences, so it is computed once and dropped when they change.
    private var cachedMenuBarNeeds: SensorNeeds?

    /// Set while the dashboard is on screen; enables the expensive samplers.
    var isDetailVisible = false {
        didSet { if isDetailVisible && !oldValue { refresh() } }
    }

    var hasSensorAccess: Bool { !registry.sensors.isEmpty || SMC.shared.isAvailable }

    private init() {
        Preferences.shared.objectWillChange
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.restartTimer() }
            }
            .store(in: &cancellables)
        refresh()
        restartTimer()
    }

    private func restartTimer() {
        cachedMenuBarNeeds = nil
        timer?.invalidate()
        let interval = max(0.5, Preferences.shared.refreshInterval)
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        // Common mode keeps updates flowing while menus are tracking.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// The SMC work one sampling cycle needs, as opposed to everything the
    /// machine exposes.
    private struct SensorNeeds {
        var keys: Set<String> = []
        var fans = false
        var cpuTemperature = false
    }

    /// Only a few menu bar readouts are SMC-backed, and each key costs a
    /// round trip, so resolve the layout down to the keys it actually draws.
    private func menuBarNeeds() -> SensorNeeds {
        if let cached = cachedMenuBarNeeds { return cached }
        var needs = SensorNeeds()
        for item in Preferences.shared.menuBarItems {
            switch item {
            case .cpuTemperature:
                needs.keys.formUnion(registry.keys(group: .cpu, kind: .temperature))
                needs.cpuTemperature = true
            case .gpuTemperature:
                needs.keys.formUnion(registry.keys(group: .gpu, kind: .temperature))
            case .systemPower:
                needs.keys.formUnion(SensorRegistry.powerRailKeys)
            case .fanSpeed:
                needs.fans = true
            case .cpuUsage, .gpuUsage, .memoryUsage, .networkRates, .batteryLevel:
                break  // not read from the SMC
            }
        }
        cachedMenuBarNeeds = needs
        return needs
    }

    func refresh() {
        cpu = cpuMonitor.sample()
        memory = memoryMonitor.sample()
        gpu = gpuMonitor.sample()
        network = networkMonitor.sample()
        battery = batteryMonitor.sample()

        // The full sweep is one SMC round trip per discovered key — hundreds of
        // them on recent hardware. While the panel is closed, read only what
        // the menu bar draws; the rest keep their last value until it opens.
        let cpuTemperatureIsFresh: Bool
        if isDetailVisible {
            registry.refresh()
            sensors = registry.sensors
            cpuTemperatureIsFresh = true
        } else {
            let needs = menuBarNeeds()
            registry.refresh(keys: needs.keys, includeFans: needs.fans)
            cpuTemperatureIsFresh = needs.cpuTemperature
        }
        fans = registry.fans
        cpuTemperature = registry.temperature(for: .cpu)
        gpuTemperature = registry.temperature(for: .gpu)
        systemPower = registry.systemPower

        cpuHistory.append(cpu.total)
        gpuHistory.append(gpu.utilisation)
        memoryHistory.append(memory.usedFraction)
        networkDownHistory.append(network.downloadRate)
        networkUpHistory.append(network.uploadRate)
        // Skipped when the reading is a stale copy, so the sparkline shows a
        // real gap rather than a flat line the sensor never reported.
        if cpuTemperatureIsFresh, let temperature = cpuTemperature {
            cpuTemperatureHistory.append(temperature.average)
        }

        // Disk capacity and the process table are comparatively costly.
        if isDetailVisible {
            disk = diskMonitor.sample()
            processMonitor.refresh { [weak self] in
                guard let self else { return }
                self.topByCPU = self.processMonitor.topByCPU
                self.topByMemory = self.processMonitor.topByMemory
            }
        }

        tick &+= 1
    }
}
