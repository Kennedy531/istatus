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
        timer?.invalidate()
        let interval = max(0.5, Preferences.shared.refreshInterval)
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        // Common mode keeps updates flowing while menus are tracking.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refresh() {
        cpu = cpuMonitor.sample()
        memory = memoryMonitor.sample()
        gpu = gpuMonitor.sample()
        network = networkMonitor.sample()
        battery = batteryMonitor.sample()

        registry.refresh()
        sensors = registry.sensors
        fans = registry.fans
        cpuTemperature = registry.temperature(for: .cpu)
        gpuTemperature = registry.temperature(for: .gpu)
        systemPower = registry.systemPower

        cpuHistory.append(cpu.total)
        gpuHistory.append(gpu.utilisation)
        memoryHistory.append(memory.usedFraction)
        networkDownHistory.append(network.downloadRate)
        networkUpHistory.append(network.uploadRate)
        if let temperature = cpuTemperature { cpuTemperatureHistory.append(temperature.average) }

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
