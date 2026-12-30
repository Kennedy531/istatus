import Foundation

enum SensorKind: String {
    case temperature, power, voltage, current, fan
}

enum SensorGroup: String, CaseIterable {
    case cpu = "CPU"
    case gpu = "GPU"
    case memory = "Memory"
    case storage = "Storage"
    case battery = "Battery"
    case wireless = "Wireless"
    case enclosure = "Enclosure"
    case power = "Power"
    case other = "Other"
}

struct Sensor: Identifiable, Hashable {
    let key: String
    let name: String
    let group: SensorGroup
    let kind: SensorKind
    var value: Double = 0

    var id: String { key }
}

/// Discovers which sensors this Mac actually exposes, then reads them.
///
/// Discovery happens once: the key set is fixed for a given machine, so the
/// per-refresh cost is just one SMC read per sensor.
final class SensorRegistry {
    static let shared = SensorRegistry()

    private(set) var sensors: [Sensor] = []
    private(set) var fans: [Fan] = []

    struct Fan: Identifiable {
        let index: Int
        var actual: Double = 0
        var minimum: Double = 0
        var maximum: Double = 0
        var target: Double = 0
        var id: Int { index }

        /// Where this fan sits in its own operating range, 0...1.
        var loadFraction: Double {
            guard maximum > minimum else { return 0 }
            return ((actual - minimum) / (maximum - minimum)).clamped(to: 0...1)
        }
    }

    private init() { discover() }

    // MARK: - Discovery

    private func discover() {
        let smc = SMC.shared
        guard smc.isAvailable else { return }
        let keys = Set(smc.allKeys())

        var found: [Sensor] = []

        for key in keys.sorted() {
            guard let kind = Self.kind(for: key) else { continue }
            // A key can be listed but unreadable; drop those now rather than
            // showing permanent zeroes later.
            guard let value = smc.read(key), Self.isPlausible(value, kind: kind) else { continue }
            let (name, group) = Self.describe(key, kind: kind)
            found.append(Sensor(key: key, name: name, group: group, kind: kind, value: value))
        }

        sensors = found.sorted { lhs, rhs in
            if lhs.group != rhs.group {
                let order = SensorGroup.allCases
                return order.firstIndex(of: lhs.group)! < order.firstIndex(of: rhs.group)!
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        // Fans are described by a family of keys per index, so build them apart.
        let fanCount = Int(smc.read("FNum") ?? 0)
        fans = (0..<max(0, min(fanCount, 8))).map { index in
            Fan(index: index,
                actual: smc.read("F\(index)Ac") ?? 0,
                minimum: smc.read("F\(index)Mn") ?? 0,
                maximum: smc.read("F\(index)Mx") ?? 0,
                target: smc.read("F\(index)Tg") ?? 0)
        }
    }

    // MARK: - Refresh

    /// Reads every discovered sensor. This is one SMC round trip per key, so
    /// on a machine with a few hundred sensors it is only worth doing while
    /// the dashboard is actually on screen — see `refresh(keys:includeFans:)`.
    func refresh() {
        let smc = SMC.shared
        for index in sensors.indices {
            read(index, using: smc)
        }
        refreshFans(using: smc)
    }

    /// Reads just `keys`, leaving every other sensor holding its last value.
    ///
    /// Used for the menu bar, which needs a handful of readouts rather than
    /// the whole set. Returns the keys it actually read, so the caller can
    /// tell whether a given aggregate is fresh this cycle.
    @discardableResult
    func refresh(keys: Set<String>, includeFans: Bool) -> Set<String> {
        guard !keys.isEmpty || includeFans else { return [] }
        let smc = SMC.shared
        var read: Set<String> = []
        for index in sensors.indices where keys.contains(sensors[index].key) {
            self.read(index, using: smc)
            read.insert(sensors[index].key)
        }
        if includeFans { refreshFans(using: smc) }
        return read
    }

    private func read(_ index: Int, using smc: SMC) {
        if let value = smc.read(sensors[index].key),
           Self.isPlausible(value, kind: sensors[index].kind) {
            sensors[index].value = value
        }
    }

    private func refreshFans(using smc: SMC) {
        for index in fans.indices {
            fans[index].actual = smc.read("F\(index)Ac") ?? fans[index].actual
            fans[index].target = smc.read("F\(index)Tg") ?? fans[index].target
        }
    }

    /// The keys backing one aggregate, for callers assembling a partial refresh.
    func keys(group: SensorGroup, kind: SensorKind) -> Set<String> {
        Set(sensors.lazy.filter { $0.group == group && $0.kind == kind }.map(\.key))
    }

    /// Whichever rail this Mac reports total system draw on.
    static let powerRailKeys = ["PSTR", "PDTR", "PPBR"]

    // MARK: - Aggregates

    private func values(group: SensorGroup, kind: SensorKind) -> [Double] {
        sensors.filter { $0.group == group && $0.kind == kind }.map(\.value)
    }

    /// Average and hottest die reading for a group, if it has any.
    func temperature(for group: SensorGroup) -> (average: Double, peak: Double)? {
        let readings = values(group: group, kind: .temperature)
        guard !readings.isEmpty else { return nil }
        return (readings.reduce(0, +) / Double(readings.count), readings.max() ?? 0)
    }

    func sensor(key: String) -> Sensor? { sensors.first { $0.key == key } }

    /// Total system power draw in watts, from whichever rail this Mac reports.
    var systemPower: Double? {
        for key in Self.powerRailKeys {
            if let sensor = sensor(key: key), sensor.value > 0 { return sensor.value }
        }
        return nil
    }

    // MARK: - Key classification

    private static func kind(for key: String) -> SensorKind? {
        guard key.count == 4 else { return nil }
        switch key.first {
        case "T": return .temperature
        case "P": return .power
        case "V": return .voltage
        case "I": return .current
        default: return nil
        }
    }

    private static func isPlausible(_ value: Double, kind: SensorKind) -> Bool {
        guard value.isFinite else { return false }
        switch kind {
        case .temperature:
            // Power-gated blocks (idle GPU clusters especially) report values
            // in the single digits. No sensor inside a running Mac is really
            // below 20 °C, so treat those as offline and keep the last good
            // reading rather than polluting the group average.
            return value >= 20 && value < 130
        case .power: return value >= 0 && value < 1000
        case .voltage: return value >= 0 && value < 100
        case .current: return value > -100 && value < 100
        case .fan: return value >= 0 && value < 20000
        }
    }

    /// Keys that read as power but are static negotiated limits, not draw.
    ///
    /// The `PHP*` family reports what the USB-C port *could* deliver (200 W on
    /// this generation), which would otherwise dominate the power rail list.
    static func isConfigurationConstant(_ key: String) -> Bool {
        key.hasPrefix("PHP")
    }

    /// Maps a raw four-character key to something a person can read.
    ///
    /// Apple never documents these, so the mapping is by observed prefix
    /// convention; anything unrecognised keeps its raw key as the label.
    private static func describe(_ key: String, kind: SensorKind) -> (String, SensorGroup) {
        if let exact = exactNames[key] { return exact }

        let prefix2 = String(key.prefix(2))
        if kind == .temperature {
            switch prefix2 {
            case "Tp": return ("Performance core \(key.suffix(2))", .cpu)
            case "Te": return ("Efficiency core \(key.suffix(2))", .cpu)
            case "TC": return ("CPU cluster \(key.suffix(2))", .cpu)
            case "Tg", "TG": return ("GPU cluster \(key.suffix(2))", .gpu)
            case "Tm": return ("SoC / memory \(key.suffix(2))", .memory)
            case "TM": return ("Memory \(key.suffix(2))", .memory)
            case "TN", "TH": return ("Storage \(key.suffix(2))", .storage)
            case "TB": return ("Battery \(key.suffix(2))", .battery)
            case "TW": return ("Wireless \(key.suffix(2))", .wireless)
            case "TS", "Ts": return ("Enclosure \(key.suffix(2))", .enclosure)
            case "TA": return ("Ambient \(key.suffix(2))", .enclosure)
            case "TD", "Td": return ("Display / chassis \(key.suffix(2))", .enclosure)
            case "Th": return ("Heatsink \(key.suffix(2))", .enclosure)
            default: return (key, .other)
            }
        }
        if kind == .power { return ("Rail \(key)", .power) }
        if kind == .voltage { return ("Voltage \(key)", .power) }
        if kind == .current { return ("Current \(key)", .power) }
        return (key, .other)
    }

    private static let exactNames: [String: (String, SensorGroup)] = [
        // Apple silicon
        "TB0T": ("Battery 1", .battery),
        "TB1T": ("Battery 2", .battery),
        "TB2T": ("Battery 3", .battery),
        "TW0P": ("Wi-Fi module", .wireless),
        "TAOL": ("Ambient (outlet)", .enclosure),
        "TCHP": ("Charger", .enclosure),
        "TCMz": ("Charger area", .enclosure),
        "TCMb": ("Charger area (2)", .enclosure),
        "TCDX": ("CPU die (max)", .cpu),
        "TSVR": ("Enclosure (top left)", .enclosure),
        "TSWR": ("Enclosure (top right)", .enclosure),
        "TSXR": ("Enclosure (bottom)", .enclosure),
        "TS0P": ("Palm rest", .enclosure),
        "PSTR": ("System total", .power),
        "PDTR": ("DC in total", .power),
        "PDBR": ("DC in (battery rail)", .power),
        "PPBR": ("Battery rail", .power),
        "PMVR": ("Memory rail", .power),
        "PSVR": ("SoC rail", .power),
        // Intel
        "TC0P": ("CPU proximity", .cpu),
        "TC0D": ("CPU die", .cpu),
        "TC0E": ("CPU PECI", .cpu),
        "TCXC": ("CPU package", .cpu),
        "TG0P": ("GPU proximity", .gpu),
        "TG0D": ("GPU die", .gpu),
        "TM0P": ("Memory proximity", .memory),
        "TA0P": ("Ambient", .enclosure),
        "Ts0P": ("Palm rest", .enclosure),
        "Ts1P": ("Palm rest (right)", .enclosure),
        "PCPC": ("CPU package cores", .power),
        "PCPG": ("GPU", .power),
        "PCPT": ("CPU package total", .power),
        "PC0C": ("CPU core", .power),
        "PDTR ": ("DC in", .power),
    ]
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
