import AppKit
import SwiftUI

enum DashboardTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case thermals = "Thermals"
    case processes = "Processes"
    case system = "System"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.50percent"
        case .thermals: return "thermometer.medium"
        case .processes: return "list.bullet.rectangle"
        case .system: return "desktopcomputer"
        }
    }
}

struct DashboardView: View {
    @ObservedObject var monitor: SystemMonitor
    /// Opens the standalone settings window; a sheet inside a popover behaves badly.
    let onOpenSettings: () -> Void
    @ObservedObject var preferences = Preferences.shared
    @State private var tab: DashboardTab = .overview

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            tabBar
            Divider()

            ScrollView {
                DashboardContent(tab: tab, monitor: monitor, preferences: preferences)
            }
            .frame(maxHeight: Theme.panelMaxHeight)

            Divider()
            footer
        }
        .frame(width: Theme.panelWidth)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "cpu.fill")
                .font(.system(size: 16))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(monitor.info.hostName)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text("\(monitor.info.chip) · up \(Format.duration(monitor.info.uptime))")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                onOpenSettings()
            } label: {
                Image(systemName: "gearshape.fill").font(.system(size: 12))
            }
            .buttonStyle(.borderless)
            .help("Settings")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(DashboardTab.allCases) { item in
                Button {
                    tab = item
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.symbol).font(.system(size: 12))
                        Text(item.rawValue).font(.system(size: 9, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(tab == item ? Color.accentColor.opacity(0.15) : .clear)
                    )
                    .foregroundStyle(tab == item ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("Every \(String(format: "%g", preferences.refreshInterval))s")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            Spacer()
            Button("Activity Monitor") {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
            }
            .buttonStyle(.borderless)
            .font(.system(size: 10))

            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(.borderless)
                .font(.system(size: 10))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// The scrolling body of one tab, split out so it can also be rendered
/// standalone (see `SelfTest`).
struct DashboardContent: View {
    let tab: DashboardTab
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var preferences: Preferences

    var body: some View {
        VStack(spacing: 10) {
            switch tab {
            case .overview: OverviewTab(monitor: monitor, unit: preferences.temperatureUnit)
            case .thermals: ThermalsTab(monitor: monitor, preferences: preferences)
            case .processes: ProcessesTab(monitor: monitor)
            case .system: SystemTab(monitor: monitor)
            }
        }
        .padding(12)
    }
}

// MARK: - Overview

private struct OverviewTab: View {
    @ObservedObject var monitor: SystemMonitor
    let unit: TemperatureUnit

    var body: some View {
        cpuCard
        gpuCard
        memoryCard
        if monitor.battery.isPresent { batteryCard }
        diskCard
        networkCard
    }

    private var cpuCard: some View {
        Card(title: "Processor", symbol: "cpu", accessory: monitor.info.coreSummary) {
            HStack(alignment: .center, spacing: 12) {
                RingGauge(fraction: monitor.cpu.total,
                          value: Format.percent(monitor.cpu.total),
                          caption: monitor.cpuTemperature.map { Format.temperature($0.average, unit: unit) },
                          color: Theme.loadColor(monitor.cpu.total))

                VStack(spacing: 5) {
                    Sparkline(values: monitor.cpuHistory.values,
                              color: Theme.loadColor(monitor.cpu.total),
                              maximum: 1.0, height: 30)
                    MetricRow(label: "User", value: Format.percent(monitor.cpu.user, decimals: 1))
                    MetricRow(label: "System", value: Format.percent(monitor.cpu.system, decimals: 1))
                    MetricRow(label: "Idle", value: Format.percent(monitor.cpu.idle, decimals: 1))
                }
            }

            if !monitor.cpu.perCore.isEmpty {
                Divider().padding(.vertical, 1)
                CoreGrid(cores: monitor.cpu.perCore, performanceCoreCount: monitor.info.performanceCores)
            }

            Divider().padding(.vertical, 1)
            MetricRow(label: "Load average",
                      value: String(format: "%.2f  %.2f  %.2f",
                                    monitor.cpu.loadAverage.one,
                                    monitor.cpu.loadAverage.five,
                                    monitor.cpu.loadAverage.fifteen))
            if let temperature = monitor.cpuTemperature {
                MetricRow(label: "Die temperature (avg / peak)",
                          value: "\(Format.temperature(temperature.average, unit: unit, decimals: 1)) / \(Format.temperature(temperature.peak, unit: unit, decimals: 1))",
                          color: Theme.temperatureColor(temperature.peak))
            }
        }
    }

    private var gpuCard: some View {
        Card(title: "Graphics", symbol: "cube.transparent",
             accessory: monitor.gpu.coreCount > 0 ? "\(monitor.gpu.coreCount)-core" : nil) {
            HStack(alignment: .center, spacing: 12) {
                RingGauge(fraction: monitor.gpu.utilisation,
                          value: Format.percent(monitor.gpu.utilisation),
                          caption: monitor.gpuTemperature.map { Format.temperature($0.average, unit: unit) },
                          color: Theme.loadColor(monitor.gpu.utilisation))

                VStack(spacing: 5) {
                    Sparkline(values: monitor.gpuHistory.values,
                              color: Theme.loadColor(monitor.gpu.utilisation),
                              maximum: 1.0, height: 30)
                    MetricRow(label: "Renderer", value: Format.percent(monitor.gpu.rendererUtilisation))
                    MetricRow(label: "Tiler", value: Format.percent(monitor.gpu.tilerUtilisation))
                    MetricRow(label: "In use", value: Format.bytes(monitor.gpu.inUseMemory))
                }
            }
            Divider().padding(.vertical, 1)
            MetricRow(label: monitor.gpu.name, value: monitor.gpu.isUnifiedMemory ? "Unified memory" : "Discrete")
            MetricRow(label: "Allocated", value: Format.bytes(monitor.gpu.allocatedMemory))
            if let temperature = monitor.gpuTemperature {
                MetricRow(label: "Die temperature (avg / peak)",
                          value: "\(Format.temperature(temperature.average, unit: unit, decimals: 1)) / \(Format.temperature(temperature.peak, unit: unit, decimals: 1))",
                          color: Theme.temperatureColor(temperature.peak))
            }
        }
    }

    private var memoryCard: some View {
        Card(title: "Memory", symbol: "memorychip", accessory: Format.bytes(monitor.memory.total)) {
            HStack {
                Text(Format.bytes(monitor.memory.used)).font(.metric(17))
                Text("used").font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer()
                Text(monitor.memory.pressureLevel.rawValue)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.loadColor(monitor.memory.pressure))
            }

            SegmentedBar(segments: [
                .init(fraction: fraction(monitor.memory.app), color: .blue, label: "App"),
                .init(fraction: fraction(monitor.memory.wired), color: .purple, label: "Wired"),
                .init(fraction: fraction(monitor.memory.compressed), color: .orange, label: "Compressed"),
                .init(fraction: fraction(monitor.memory.cached), color: .gray.opacity(0.5), label: "Cached"),
            ])

            HStack(spacing: 10) {
                legend(.blue, "App"); legend(.purple, "Wired")
                legend(.orange, "Compressed"); legend(.gray.opacity(0.5), "Cached")
            }

            Sparkline(values: monitor.memoryHistory.values, color: .blue, maximum: 1.0, height: 26)

            Divider().padding(.vertical, 1)
            MetricRow(label: "App memory", value: Format.bytes(monitor.memory.app))
            MetricRow(label: "Wired", value: Format.bytes(monitor.memory.wired))
            MetricRow(label: "Compressed", value: Format.bytes(monitor.memory.compressed))
            MetricRow(label: "Cached files", value: Format.bytes(monitor.memory.cached))
            MetricRow(label: "Free", value: Format.bytes(monitor.memory.free))
            MetricRow(label: "Memory pressure", value: Format.percent(monitor.memory.pressure),
                      color: Theme.loadColor(monitor.memory.pressure))
            MetricRow(label: "Swap used",
                      value: "\(Format.bytes(monitor.memory.swapUsed)) of \(Format.bytes(monitor.memory.swapTotal))")
        }
    }

    private var batteryCard: some View {
        let battery = monitor.battery
        return Card(title: "Battery", symbol: batterySymbol(battery),
                    accessory: battery.isPluggedIn ? "Power adapter" : "On battery") {
            HStack {
                Text(Format.percent(battery.charge)).font(.metric(17))
                if let remaining = battery.timeRemaining {
                    Text(battery.isCharging ? "until full" : "remaining")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                    Text(Format.minutes(remaining)).font(.metric(11)).foregroundStyle(.secondary)
                }
                Spacer()
                Text(battery.condition)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(battery.condition == "Normal" ? .green : .orange)
            }

            MeterBar(fraction: battery.charge,
                     color: Theme.batteryColor(battery.charge, charging: battery.isCharging),
                     height: 8)

            Divider().padding(.vertical, 1)
            MetricRow(label: "Health (of design capacity)", value: Format.percent(battery.health, decimals: 1),
                      color: battery.health < 0.8 ? .orange : .primary)
            MetricRow(label: "Cycle count", value: "\(battery.cycleCount) of \(battery.designCycleCount)")
            MetricRow(label: "Capacity",
                      value: "\(battery.currentCapacity) / \(battery.maxCapacity) mAh (design \(battery.designCapacity))")
            MetricRow(label: "Voltage", value: String(format: "%.2f V", battery.voltage))
            MetricRow(label: battery.amperage >= 0 ? "Charge current" : "Discharge current",
                      value: String(format: "%.2f A", abs(battery.amperage)))
            MetricRow(label: battery.powerFlow >= 0 ? "Charging at" : "Drawing",
                      value: Format.watts(abs(battery.powerFlow)),
                      color: battery.powerFlow >= 0 ? .green : .primary)
            MetricRow(label: "Temperature", value: Format.temperature(battery.temperature, unit: unit, decimals: 1),
                      color: Theme.temperatureColor(battery.temperature))
            if battery.adapterWatts > 0 {
                MetricRow(label: "Adapter", value: "\(battery.adapterName ?? "Connected") · \(battery.adapterWatts) W")
            }
            if let power = monitor.systemPower {
                MetricRow(label: "System power draw", value: Format.watts(power), symbol: "bolt.fill")
            }
        }
    }

    private var diskCard: some View {
        Card(title: "Storage", symbol: "internaldrive", accessory: monitor.disk.name) {
            HStack {
                Text(Format.bytes(monitor.disk.free)).font(.metric(17))
                Text("free of \(Format.bytes(monitor.disk.total))")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer()
                Text(Format.percent(monitor.disk.usedFraction))
                    .font(.metric(11))
                    .foregroundStyle(Theme.loadColor(monitor.disk.usedFraction))
            }
            MeterBar(fraction: monitor.disk.usedFraction, color: Theme.loadColor(monitor.disk.usedFraction))
            Divider().padding(.vertical, 1)
            MetricRow(label: "Read", value: Format.rate(monitor.disk.readRate), symbol: "arrow.down")
            MetricRow(label: "Write", value: Format.rate(monitor.disk.writeRate), symbol: "arrow.up")
            MetricRow(label: "Total read since boot", value: Format.bytes(monitor.disk.totalRead))
            MetricRow(label: "Total written since boot", value: Format.bytes(monitor.disk.totalWritten))
        }
    }

    private var networkCard: some View {
        Card(title: "Network", symbol: "network", accessory: monitor.network.interfaceKind) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 1) {
                    Label(Format.rate(monitor.network.downloadRate), systemImage: "arrow.down")
                        .font(.metric(12)).foregroundStyle(.blue)
                    Label(Format.rate(monitor.network.uploadRate), systemImage: "arrow.up")
                        .font(.metric(12)).foregroundStyle(.green)
                }
                Sparkline(values: monitor.networkDownHistory.values, color: .blue, height: 32)
            }
            Divider().padding(.vertical, 1)
            MetricRow(label: "Interface", value: monitor.network.interface)
            if let address = monitor.network.localAddress {
                MetricRow(label: "Local IP", value: address)
            }
            MetricRow(label: "Downloaded this session", value: Format.bytes(monitor.network.sessionDownloaded))
            MetricRow(label: "Uploaded this session", value: Format.bytes(monitor.network.sessionUploaded))
            MetricRow(label: "Downloaded since boot", value: Format.bytes(monitor.network.totalDownloaded))
            MetricRow(label: "Uploaded since boot", value: Format.bytes(monitor.network.totalUploaded))
        }
    }

    // MARK: helpers

    private func fraction(_ bytes: UInt64) -> Double {
        monitor.memory.total > 0 ? Double(bytes) / Double(monitor.memory.total) : 0
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 6, height: 6)
            Text(text).font(.system(size: 9)).foregroundStyle(.secondary)
        }
    }

    private func batterySymbol(_ battery: BatteryStatus) -> String {
        if battery.isCharging { return "battery.100.bolt" }
        switch battery.charge {
        case ..<0.15: return "battery.0"
        case ..<0.40: return "battery.25"
        case ..<0.65: return "battery.50"
        case ..<0.90: return "battery.75"
        default: return "battery.100"
        }
    }
}

// MARK: - Thermals

private struct ThermalsTab: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var preferences: Preferences
    @ObservedObject private var fanControl = FanControl.shared

    private var unit: TemperatureUnit { preferences.temperatureUnit }

    var body: some View {
        if !monitor.hasSensorAccess {
            Card(title: "Sensors", symbol: "exclamationmark.triangle") {
                Text("No sensor data available on this Mac.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }

        fansCard
        summaryCard

        ForEach(SensorGroup.allCases, id: \.self) { group in
            let sensors = temperatureSensors(in: group)
            if !sensors.isEmpty {
                Card(title: group.rawValue, symbol: symbol(for: group),
                     accessory: "\(sensors.count) sensor\(sensors.count == 1 ? "" : "s")") {
                    ForEach(preferences.showAllSensors ? sensors : Array(sensors.prefix(8))) { sensor in
                        sensorRow(sensor)
                    }
                    if !preferences.showAllSensors, sensors.count > 8 {
                        Text("+ \(sensors.count - 8) more — enable “Show every sensor” in settings")
                            .font(.system(size: 9)).foregroundStyle(.tertiary)
                    }
                }
            }
        }

        powerCard
    }

    private var summaryCard: some View {
        Card(title: "Summary", symbol: "thermometer.medium") {
            if let cpu = monitor.cpuTemperature {
                MetricRow(label: "CPU average", value: Format.temperature(cpu.average, unit: unit, decimals: 1),
                          color: Theme.temperatureColor(cpu.average))
                MetricRow(label: "CPU hotspot", value: Format.temperature(cpu.peak, unit: unit, decimals: 1),
                          color: Theme.temperatureColor(cpu.peak))
            }
            if let gpu = monitor.gpuTemperature {
                MetricRow(label: "GPU average", value: Format.temperature(gpu.average, unit: unit, decimals: 1),
                          color: Theme.temperatureColor(gpu.average))
                MetricRow(label: "GPU hotspot", value: Format.temperature(gpu.peak, unit: unit, decimals: 1),
                          color: Theme.temperatureColor(gpu.peak))
            }
            if let temperature = monitor.sensors.first(where: { $0.group == .storage && $0.kind == .temperature }) {
                MetricRow(label: "Storage", value: Format.temperature(temperature.value, unit: unit, decimals: 1),
                          color: Theme.temperatureColor(temperature.value))
            }
            if monitor.battery.isPresent {
                MetricRow(label: "Battery", value: Format.temperature(monitor.battery.temperature, unit: unit, decimals: 1),
                          color: Theme.temperatureColor(monitor.battery.temperature))
            }
            if let power = monitor.systemPower {
                MetricRow(label: "System power", value: Format.watts(power), symbol: "bolt.fill")
            }
            Sparkline(values: monitor.cpuTemperatureHistory.values, color: .orange, height: 30)
        }
    }

    private var fansCard: some View {
        Card(title: "Fan speed", symbol: "fan",
             accessory: monitor.fans.isEmpty ? "Not available" : "\(monitor.fans.count)") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 2) {
                    ForEach(FanPreset.allCases) { preset in
                        Button {
                            fanControl.select(preset)
                        } label: {
                            Text(preset.label)
                                .font(.system(size: 10, weight: .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(fanControl.selected == preset ? Color.accentColor.opacity(0.18) : .clear)
                                )
                                .foregroundStyle(fanControl.selected == preset ? Color.accentColor : Color.secondary)
                                // A plain button only hit-tests what it draws, and the
                                // unselected fill is clear — without this only the glyphs
                                // of the label respond to clicks.
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Theme.track, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .allowsHitTesting(!monitor.fans.isEmpty && !(fanControl.isWorking && fanControl.selected == .automatic))
                .opacity(monitor.fans.isEmpty ? 0.5 : 1)

                HStack(spacing: 5) {
                    if fanControl.isWorking {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: monitor.fans.isEmpty ? "fan.slash" :
                                (fanControl.errorMessage == nil ? "shield.checkered" : "exclamationmark.triangle.fill"))
                            .font(.system(size: 9))
                            .foregroundStyle(fanControl.errorMessage == nil || monitor.fans.isEmpty ? Color.secondary : Color.orange)
                    }
                    Text(monitor.fans.isEmpty ? "No controllable fan reported on this Mac" :
                            (fanControl.errorMessage ?? fanControl.message))
                        .font(.system(size: 9))
                        .foregroundStyle(fanControl.errorMessage == nil || monitor.fans.isEmpty ? Color.secondary : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !monitor.fans.isEmpty {
                    Text("Manual presets use each fan’s hardware range and require administrator approval.")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !monitor.fans.isEmpty {
                Divider().padding(.vertical, 1)
            }

            ForEach(monitor.fans) { fan in
                VStack(spacing: 4) {
                    HStack {
                        Text("Fan \(fan.index + 1)").font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        // Apple silicon laptops stop their fans entirely when cool.
                        Text(fan.actual < 1 ? "Off" : Format.rpm(fan.actual))
                            .font(.metric(12))
                            .foregroundStyle(fan.actual < 1 ? .secondary : .primary)
                    }
                    MeterBar(fraction: fan.loadFraction, color: Theme.loadColor(fan.loadFraction), height: 5)
                    HStack {
                        Text("min \(Format.rpm(fan.minimum))").font(.system(size: 9)).foregroundStyle(.tertiary)
                        Spacer()
                        Text("target \(Format.rpm(fan.target))").font(.system(size: 9)).foregroundStyle(.tertiary)
                        Spacer()
                        Text("max \(Format.rpm(fan.maximum))").font(.system(size: 9)).foregroundStyle(.tertiary)
                    }
                }
                .padding(.bottom, 2)
            }
        }
    }

    private var powerCard: some View {
        // Split by unit: sorting watts and volts together ranks a 12 V rail
        // above every real power reading.
        let rails = monitor.sensors.filter {
            $0.group == .power && $0.value > 0.005 && !SensorRegistry.isConfigurationConstant($0.key)
        }
        let watts = rails.filter { $0.kind == .power }.sorted { $0.value > $1.value }
        let volts = rails.filter { $0.kind == .voltage }.sorted { $0.value > $1.value }
        let amps = rails.filter { $0.kind == .current }.sorted { $0.value > $1.value }
        let limit = preferences.showAllSensors ? Int.max : 6

        return Group {
            if !watts.isEmpty {
                Card(title: "Power draw", symbol: "bolt", accessory: "\(watts.count) rails") {
                    ForEach(Array(watts.prefix(limit))) { sensor in
                        MetricRow(label: sensor.name, value: Format.watts(sensor.value))
                    }
                    if watts.count > limit { moreNote(watts.count - limit) }
                }
            }
            if !volts.isEmpty {
                Card(title: "Voltage", symbol: "powerplug", accessory: "\(volts.count) rails") {
                    ForEach(Array(volts.prefix(limit))) { sensor in
                        MetricRow(label: sensor.name, value: String(format: "%.2f V", sensor.value))
                    }
                    if volts.count > limit { moreNote(volts.count - limit) }
                }
            }
            if !amps.isEmpty {
                Card(title: "Current", symbol: "alternatingcurrent", accessory: "\(amps.count) rails") {
                    ForEach(Array(amps.prefix(limit))) { sensor in
                        MetricRow(label: sensor.name, value: String(format: "%.2f A", sensor.value))
                    }
                    if amps.count > limit { moreNote(amps.count - limit) }
                }
            }
        }
    }

    private func moreNote(_ count: Int) -> some View {
        Text("+ \(count) more — enable “Show every sensor” in settings")
            .font(.system(size: 9)).foregroundStyle(.tertiary)
    }

    private func temperatureSensors(in group: SensorGroup) -> [Sensor] {
        monitor.sensors
            .filter { $0.group == group && $0.kind == .temperature }
            .sorted { $0.value > $1.value }
    }

    private func sensorRow(_ sensor: Sensor) -> some View {
        HStack(spacing: 8) {
            Text(sensor.name).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 6)
            MeterBar(fraction: (sensor.value - 20) / 80,
                     color: Theme.temperatureColor(sensor.value), height: 4)
                .frame(width: 44)
            Text(Format.temperature(sensor.value, unit: unit, decimals: 1))
                .font(.metric(11, weight: .medium))
                .foregroundStyle(Theme.temperatureColor(sensor.value))
                .frame(width: 52, alignment: .trailing)
        }
    }

    private func symbol(for group: SensorGroup) -> String {
        switch group {
        case .cpu: return "cpu"
        case .gpu: return "cube.transparent"
        case .memory: return "memorychip"
        case .storage: return "internaldrive"
        case .battery: return "battery.100"
        case .wireless: return "wifi"
        case .enclosure: return "macbook"
        case .power: return "bolt"
        case .other: return "sensor"
        }
    }
}

// MARK: - Processes

private struct ProcessesTab: View {
    @ObservedObject var monitor: SystemMonitor

    var body: some View {
        Card(title: "Top by CPU", symbol: "cpu", accessory: Format.percent(monitor.cpu.total)) {
            if monitor.topByCPU.isEmpty {
                Text("Sampling…").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            ForEach(monitor.topByCPU) { process in
                ProcessRow(process: process,
                           trailing: String(format: "%.1f%%", process.cpu),
                           fraction: process.cpu / 100.0,
                           color: Theme.loadColor(process.cpu / 100.0))
            }
        }

        Card(title: "Top by memory", symbol: "memorychip", accessory: Format.bytes(monitor.memory.used)) {
            if monitor.topByMemory.isEmpty {
                Text("Sampling…").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            ForEach(monitor.topByMemory) { process in
                ProcessRow(process: process,
                           trailing: Format.bytes(process.memory),
                           fraction: monitor.memory.total > 0 ? Double(process.memory) / Double(monitor.memory.total) : 0,
                           color: .blue)
            }
        }

        Card(title: "Note", symbol: "info.circle") {
            Text("CPU percentages are per core, so one fully busy core reads 100%. This Mac has \(monitor.info.totalCores) cores, giving a \(monitor.info.totalCores * 100)% ceiling.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - System

private struct SystemTab: View {
    @ObservedObject var monitor: SystemMonitor

    var body: some View {
        Card(title: "This Mac", symbol: "desktopcomputer") {
            MetricRow(label: "Name", value: monitor.info.hostName)
            MetricRow(label: "Model", value: monitor.info.modelName)
            MetricRow(label: "Identifier", value: monitor.info.modelIdentifier)
            MetricRow(label: "Chip", value: monitor.info.chip)
            MetricRow(label: "CPU cores", value: monitor.info.coreSummary)
            if monitor.gpu.coreCount > 0 {
                MetricRow(label: "GPU cores", value: "\(monitor.gpu.coreCount)")
            }
            MetricRow(label: "Memory", value: Format.bytes(monitor.info.physicalMemory))
            MetricRow(label: "macOS", value: "\(monitor.info.osVersion) (\(monitor.info.osBuild))")
        }

        Card(title: "Uptime", symbol: "clock") {
            MetricRow(label: "Running for", value: Format.duration(monitor.info.uptime))
            MetricRow(label: "Booted", value: monitor.info.bootTime.formatted(date: .abbreviated, time: .shortened))
        }

        Card(title: "Sensor sources", symbol: "sensor") {
            MetricRow(label: "SMC", value: SMC.shared.isAvailable ? "Connected" : "Unavailable",
                      color: SMC.shared.isAvailable ? .green : .orange)
            MetricRow(label: "HID sensors", value: HIDSensors.shared.isAvailable ? "Available" : "Unavailable",
                      color: HIDSensors.shared.isAvailable ? .green : .secondary)
            MetricRow(label: "Discovered sensors", value: "\(monitor.sensors.count)")
            MetricRow(label: "Fans", value: "\(monitor.fans.count)")
        }

        Card(title: "About", symbol: "info.circle") {
            Text("iStatus reads sensors directly from the SMC and IOKit. It never writes to hardware, needs no kernel extension, and sends nothing off the machine.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
