import Foundation

enum Format {
    /// Bytes as a human-readable size. `compact` drops the space before the unit.
    static func bytes(_ value: UInt64, compact: Bool = false) -> String {
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var size = Double(value)
        var index = 0
        while size >= 1024, index < units.count - 1 { size /= 1024; index += 1 }
        let decimals = (index >= 2 && size < 100) ? 1 : 0
        let separator = compact ? "" : " "
        return String(format: "%.\(decimals)f\(separator)%@", size, units[index])
    }

    /// Transfer rate. Uses per-second byte units, matching Activity Monitor.
    static func rate(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond.isFinite, bytesPerSecond >= 1 else { return "0 KB/s" }
        return bytes(UInt64(bytesPerSecond)) + "/s"
    }

    static func percent(_ fraction: Double, decimals: Int = 0) -> String {
        String(format: "%.\(decimals)f%%", (fraction * 100).clamped(to: 0...100))
    }

    static func temperature(_ celsius: Double, unit: TemperatureUnit, decimals: Int = 0) -> String {
        let value = unit == .celsius ? celsius : celsius * 9 / 5 + 32
        return String(format: "%.\(decimals)f°\(unit == .celsius ? "C" : "F")", value)
    }

    static func watts(_ value: Double) -> String {
        String(format: value < 10 ? "%.2f W" : "%.1f W", value)
    }

    static func rpm(_ value: Double) -> String {
        String(format: "%.0f RPM", value)
    }

    /// Duration as "3d 4h 12m", dropping empty leading components.
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let minutes = (total % 3600) / 60
        if days > 0 { return "\(days)d \(hours)h \(minutes)m" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(minutes)m"
    }

    static func minutes(_ value: Int) -> String {
        value >= 60 ? "\(value / 60)h \(value % 60)m" : "\(value)m"
    }
}
