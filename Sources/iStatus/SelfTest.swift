import AppKit
import SwiftUI

/// Diagnostic mode: `iStatus --selftest [output.png]`.
///
/// Samples every monitor, prints what it found, and renders the dashboard to
/// a PNG. Useful for checking sensor coverage on a machine without having to
/// open the panel and read it by eye.
@MainActor
enum SelfTest {
    static func run(outputPath: String?) -> Never {
        let monitor = SystemMonitor.shared
        monitor.isDetailVisible = true

        // CPU and I/O figures are deltas, so let a few samples accumulate.
        RunLoop.main.run(until: Date().addingTimeInterval(2.5))
        monitor.refresh()
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))

        printReport(monitor)
        if let outputPath {
            render(monitor: monitor, to: outputPath)
            renderMenuBarItem(monitor: monitor, to: outputPath)
        }
        exit(0)
    }

    /// Creates a real status item and captures its button, so the menu bar
    /// layout can be checked without taking a screenshot of the whole display.
    private static func renderMenuBarItem(monitor: SystemMonitor, to path: String) {
        let base = (path as NSString).deletingPathExtension
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(statusItem) }

        guard let button = statusItem.button else {
            print("could not create a status item")
            return
        }
        button.image = MenuBarRenderer.image(monitor: monitor, preferences: Preferences.shared)
        button.imagePosition = .imageOnly
        button.layoutSubtreeIfNeeded()

        let bounds = button.bounds
        guard bounds.width > 1, bounds.height > 1,
              let rep = button.bitmapImageRepForCachingDisplay(in: bounds) else {
            print("status item has no drawable bounds (\(bounds.width)x\(bounds.height))")
            return
        }
        button.cacheDisplay(in: bounds, to: rep)

        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        let destination = "\(base)-menubar.png"
        try? png.write(to: URL(fileURLWithPath: destination))
        print(String(format: "status item is %.0f x %.0f pt, captured to %@",
                     bounds.width, bounds.height, destination))
    }

    // MARK: - Report

    private static func printReport(_ monitor: SystemMonitor) {
        let unit = Preferences.shared.temperatureUnit
        func heading(_ text: String) { print("\n── \(text) " + String(repeating: "─", count: max(0, 46 - text.count))) }
        func row(_ label: String, _ value: String) {
            print("  \(label.padding(toLength: 30, withPad: " ", startingAt: 0)) \(value)")
        }

        heading("Machine")
        row("Model", monitor.info.modelName)
        row("Identifier", monitor.info.modelIdentifier)
        row("Chip", monitor.info.chip)
        row("CPU cores", monitor.info.coreSummary)
        row("GPU cores", monitor.gpu.coreCount > 0 ? "\(monitor.gpu.coreCount)" : "unknown")
        row("Memory", Format.bytes(monitor.info.physicalMemory))
        row("macOS", "\(monitor.info.osVersion) (\(monitor.info.osBuild))")
        row("Uptime", Format.duration(monitor.info.uptime))

        heading("Sensor sources")
        row("SMC", SMC.shared.isAvailable ? "connected" : "UNAVAILABLE")
        row("HID sensors", HIDSensors.shared.isAvailable ? "available" : "unavailable")
        row("Sensors discovered", "\(monitor.sensors.count)")
        row("Fans", "\(monitor.fans.count)")

        heading("CPU")
        row("Total load", Format.percent(monitor.cpu.total, decimals: 1))
        row("User / system / idle", "\(Format.percent(monitor.cpu.user, decimals: 1)) / \(Format.percent(monitor.cpu.system, decimals: 1)) / \(Format.percent(monitor.cpu.idle, decimals: 1))")
        row("Per-core samples", "\(monitor.cpu.perCore.count)")
        row("Load average", String(format: "%.2f %.2f %.2f", monitor.cpu.loadAverage.one, monitor.cpu.loadAverage.five, monitor.cpu.loadAverage.fifteen))
        if let temperature = monitor.cpuTemperature {
            row("Temperature avg / peak", "\(Format.temperature(temperature.average, unit: unit, decimals: 1)) / \(Format.temperature(temperature.peak, unit: unit, decimals: 1))")
        } else {
            row("Temperature", "NOT AVAILABLE")
        }

        heading("GPU")
        row("Name", monitor.gpu.name)
        row("Utilisation", Format.percent(monitor.gpu.utilisation, decimals: 1))
        row("Renderer / tiler", "\(Format.percent(monitor.gpu.rendererUtilisation)) / \(Format.percent(monitor.gpu.tilerUtilisation))")
        row("In use / allocated", "\(Format.bytes(monitor.gpu.inUseMemory)) / \(Format.bytes(monitor.gpu.allocatedMemory))")
        if let temperature = monitor.gpuTemperature {
            row("Temperature avg / peak", "\(Format.temperature(temperature.average, unit: unit, decimals: 1)) / \(Format.temperature(temperature.peak, unit: unit, decimals: 1))")
        } else {
            row("Temperature", "NOT AVAILABLE")
        }

        heading("Memory")
        row("Used / total", "\(Format.bytes(monitor.memory.used)) / \(Format.bytes(monitor.memory.total))")
        row("App / wired / compressed", "\(Format.bytes(monitor.memory.app)) / \(Format.bytes(monitor.memory.wired)) / \(Format.bytes(monitor.memory.compressed))")
        row("Cached / free", "\(Format.bytes(monitor.memory.cached)) / \(Format.bytes(monitor.memory.free))")
        row("Pressure", "\(Format.percent(monitor.memory.pressure)) (\(monitor.memory.pressureLevel.rawValue))")
        row("Swap", "\(Format.bytes(monitor.memory.swapUsed)) of \(Format.bytes(monitor.memory.swapTotal))")

        heading("Fans")
        if monitor.fans.isEmpty { row("—", "no fans reported") }
        for fan in monitor.fans {
            row("Fan \(fan.index + 1)", "\(Format.rpm(fan.actual))  (min \(Format.rpm(fan.minimum)), max \(Format.rpm(fan.maximum)), target \(Format.rpm(fan.target)))")
        }

        heading("Storage")
        row("Volume", monitor.disk.name)
        row("Free / total", "\(Format.bytes(monitor.disk.free)) / \(Format.bytes(monitor.disk.total))")
        row("Read / write", "\(Format.rate(monitor.disk.readRate)) / \(Format.rate(monitor.disk.writeRate))")

        heading("Network")
        row("Interface", "\(monitor.network.interface) (\(monitor.network.interfaceKind))")
        row("Local IP", monitor.network.localAddress ?? "—")
        row("Down / up", "\(Format.rate(monitor.network.downloadRate)) / \(Format.rate(monitor.network.uploadRate))")

        heading("Battery")
        if monitor.battery.isPresent {
            let battery = monitor.battery
            row("Charge", Format.percent(battery.charge))
            row("State", battery.isCharging ? "charging" : (battery.isPluggedIn ? "plugged in" : "on battery"))
            row("Health", "\(Format.percent(battery.health, decimals: 1)) (\(battery.condition))")
            row("Cycles", "\(battery.cycleCount) of \(battery.designCycleCount)")
            row("Capacity mAh", "\(battery.currentCapacity) / \(battery.maxCapacity) (design \(battery.designCapacity))")
            row("Voltage / current", String(format: "%.2f V / %.2f A", battery.voltage, battery.amperage))
            row("Power flow", Format.watts(battery.powerFlow))
            row("Temperature", Format.temperature(battery.temperature, unit: unit, decimals: 1))
            if let remaining = battery.timeRemaining { row("Time remaining", Format.minutes(remaining)) }
            if battery.adapterWatts > 0 { row("Adapter", "\(battery.adapterName ?? "?") \(battery.adapterWatts) W") }
        } else {
            row("—", "no battery")
        }

        heading("Power")
        row("System draw", monitor.systemPower.map(Format.watts) ?? "NOT AVAILABLE")

        heading("Temperature sensors by group")
        for group in SensorGroup.allCases {
            let sensors = monitor.sensors.filter { $0.group == group && $0.kind == .temperature }
            guard !sensors.isEmpty else { continue }
            let hottest = sensors.max { $0.value < $1.value }!
            row(group.rawValue, "\(sensors.count) sensors, hottest \(hottest.name) at \(Format.temperature(hottest.value, unit: unit, decimals: 1))")
        }

        heading("Top processes by CPU")
        for process in monitor.topByCPU {
            row(process.name, String(format: "%.1f%%  %@", process.cpu, Format.bytes(process.memory)))
        }

        heading("Menu bar")
        let title = MenuBarRenderer.render(monitor: monitor, preferences: Preferences.shared)
        row("Enabled readouts", Preferences.shared.menuBarItems.map(\.label).joined(separator: ", "))
        row("Rendered text", "\"\(title.string.replacingOccurrences(of: "\n", with: " ⏎ "))\"")
        print("")
    }

    // MARK: - Render

    /// Renders each tab to `<name>-<tab>.png`.
    ///
    /// Tabs render without their scroll view: `ImageRenderer` only captures a
    /// `ScrollView`'s visible rectangle, which would clip most of the content.
    private static func render(monitor: SystemMonitor, to path: String) {
        let base = (path as NSString).deletingPathExtension
        let ext = (path as NSString).pathExtension.isEmpty ? "png" : (path as NSString).pathExtension

        for tab in DashboardTab.allCases {
            let view = DashboardContent(tab: tab, monitor: monitor, preferences: Preferences.shared)
                .frame(width: Theme.panelWidth)
                .background(Color(nsColor: .windowBackgroundColor))

            let renderer = ImageRenderer(content: view)
            renderer.scale = 2

            let destination = "\(base)-\(tab.rawValue.lowercased()).\(ext)"
            guard let image = renderer.nsImage,
                  let tiff = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff),
                  let png = bitmap.representation(using: .png, properties: [:]) else {
                print("could not render \(tab.rawValue)")
                continue
            }
            do {
                try png.write(to: URL(fileURLWithPath: destination))
                print("rendered \(tab.rawValue) to \(destination)")
            } catch {
                print("could not write \(destination): \(error.localizedDescription)")
            }
        }
    }
}
