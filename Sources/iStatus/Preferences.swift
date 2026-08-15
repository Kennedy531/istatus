import Foundation
import ServiceManagement
import SwiftUI

enum TemperatureUnit: String, CaseIterable, Identifiable {
    case celsius, fahrenheit
    var id: String { rawValue }
    var label: String { self == .celsius ? "Celsius" : "Fahrenheit" }
}

/// What can be shown in the menu bar itself.
enum MenuBarItem: String, CaseIterable, Identifiable {
    case cpuUsage, cpuTemperature, gpuUsage, gpuTemperature
    case memoryUsage, networkRates, fanSpeed, batteryLevel, systemPower

    var id: String { rawValue }

    var label: String {
        switch self {
        case .cpuUsage: return "CPU load"
        case .cpuTemperature: return "CPU temperature"
        case .gpuUsage: return "GPU load"
        case .gpuTemperature: return "GPU temperature"
        case .memoryUsage: return "Memory used"
        case .networkRates: return "Network up/down"
        case .fanSpeed: return "Fan speed"
        case .batteryLevel: return "Battery"
        case .systemPower: return "System power"
        }
    }

    var symbol: String {
        switch self {
        case .cpuUsage, .cpuTemperature: return "cpu"
        case .gpuUsage, .gpuTemperature: return "cube.transparent"
        case .memoryUsage: return "memorychip"
        case .networkRates: return "arrow.up.arrow.down"
        case .fanSpeed: return "fan"
        case .batteryLevel: return "battery.100"
        case .systemPower: return "bolt"
        }
    }
}

/// User settings, persisted to `UserDefaults`.
///
/// These are `@Published` rather than `@AppStorage`: the latter only
/// republishes when it lives inside a `View`, so in an `ObservableObject` it
/// would write to disk without ever telling the UI or the sampling timer.
final class Preferences: ObservableObject {
    static let shared = Preferences()

    private let defaults = UserDefaults.standard

    private enum Key {
        static let refreshInterval = "refreshInterval"
        static let temperatureUnit = "temperatureUnit"
        static let menuBarItems = "menuBarItems"
        static let showMenuBarIcons = "showMenuBarIcons"
        static let showAllSensors = "showAllSensors"
        static let compactMenuBar = "compactMenuBar"
    }

    @Published var refreshInterval: Double {
        didSet { defaults.set(refreshInterval, forKey: Key.refreshInterval) }
    }
    @Published var temperatureUnit: TemperatureUnit {
        didSet { defaults.set(temperatureUnit.rawValue, forKey: Key.temperatureUnit) }
    }
    @Published var showMenuBarIcons: Bool {
        didSet { defaults.set(showMenuBarIcons, forKey: Key.showMenuBarIcons) }
    }
    @Published var showAllSensors: Bool {
        didSet { defaults.set(showAllSensors, forKey: Key.showAllSensors) }
    }
    @Published var compactMenuBar: Bool {
        didSet { defaults.set(compactMenuBar, forKey: Key.compactMenuBar) }
    }

    /// Stored as raw values; always returned in canonical case order so the
    /// menu bar layout doesn't reshuffle when an item is toggled.
    @Published private var enabledItems: Set<String> {
        didSet { defaults.set(Array(enabledItems), forKey: Key.menuBarItems) }
    }

    var menuBarItems: [MenuBarItem] {
        MenuBarItem.allCases.filter { enabledItems.contains($0.rawValue) }
    }

    private init() {
        defaults.register(defaults: [
            Key.refreshInterval: 2.0,
            Key.showMenuBarIcons: true,
            Key.showAllSensors: false,
            Key.compactMenuBar: false,
            Key.temperatureUnit: TemperatureUnit.celsius.rawValue,
            Key.menuBarItems: [MenuBarItem.cpuUsage.rawValue, MenuBarItem.cpuTemperature.rawValue],
        ])

        refreshInterval = defaults.double(forKey: Key.refreshInterval)
        temperatureUnit = TemperatureUnit(rawValue: defaults.string(forKey: Key.temperatureUnit) ?? "") ?? .celsius
        showMenuBarIcons = defaults.bool(forKey: Key.showMenuBarIcons)
        showAllSensors = defaults.bool(forKey: Key.showAllSensors)
        compactMenuBar = defaults.bool(forKey: Key.compactMenuBar)

        let stored = defaults.stringArray(forKey: Key.menuBarItems) ?? []
        let valid = Set(stored).intersection(Set(MenuBarItem.allCases.map(\.rawValue)))
        enabledItems = valid.isEmpty ? [MenuBarItem.cpuUsage.rawValue] : valid
    }

    func isEnabled(_ item: MenuBarItem) -> Bool { enabledItems.contains(item.rawValue) }

    func toggle(_ item: MenuBarItem) {
        if enabledItems.contains(item.rawValue) {
            // Keep at least one readout so the item never becomes invisible.
            guard enabledItems.count > 1 else { return }
            enabledItems.remove(item.rawValue)
        } else {
            enabledItems.insert(item.rawValue)
        }
    }

    // MARK: - Launch at login

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue {
                    if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
                } else {
                    if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
                }
            } catch {
                NSLog("iStatus: could not update login item: \(error.localizedDescription)")
            }
        }
    }
}
