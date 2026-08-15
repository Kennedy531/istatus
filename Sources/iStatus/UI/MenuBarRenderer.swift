import AppKit

/// Builds the compact text that lives in the menu bar itself.
///
/// One or two lines depending on how many readouts are enabled, with
/// tabular figures so the item doesn't shuffle sideways as numbers change.
@MainActor
enum MenuBarRenderer {
    /// The status bar gives a button 22 pt; leave a hair of breathing room so
    /// the second line of a two-line readout isn't clipped.
    private static let imageHeight: CGFloat = 20

    /// Draws the readout into a template image.
    ///
    /// Setting `attributedTitle` directly lets AppKit place the text on a
    /// single baseline, which clips multi-line layouts. Rendering to an image
    /// gives exact control, and a template image tracks the menu bar's
    /// light/dark appearance for free.
    static func image(monitor: SystemMonitor, preferences: Preferences) -> NSImage {
        let text = render(monitor: monitor, preferences: preferences)
        let measured = text.boundingRect(with: NSSize(width: 600, height: 60),
                                         options: [.usesLineFragmentOrigin, .usesFontLeading])
        let width = max(12, ceil(measured.width) + 2)
        let height = ceil(measured.height)

        let image = NSImage(size: NSSize(width: width, height: imageHeight), flipped: false) { _ in
            text.draw(with: CGRect(x: 1, y: (imageHeight - height) / 2, width: width - 2, height: height),
                      options: [.usesLineFragmentOrigin, .usesFontLeading])
            return true
        }
        image.isTemplate = true
        return image
    }

    static func render(monitor: SystemMonitor, preferences: Preferences) -> NSAttributedString {
        let items = preferences.menuBarItems
        guard !items.isEmpty else { return NSAttributedString(string: "iStatus") }

        let readouts = items.map { readout(for: $0, monitor: monitor) }
        let useSingleLine = preferences.compactMenuBar || readouts.count == 1

        return useSingleLine
            ? singleLine(readouts, showIcons: preferences.showMenuBarIcons)
            : twoLines(readouts, showIcons: preferences.showMenuBarIcons)
    }

    // MARK: - Layout

    private static func singleLine(_ readouts: [Readout], showIcons: Bool) -> NSAttributedString {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let result = NSMutableAttributedString()
        for (index, readout) in readouts.enumerated() {
            if index > 0 { result.append(NSAttributedString(string: "  ")) }
            append(readout, to: result, font: font, showIcons: showIcons)
        }
        result.addAttributes([.font: font, .foregroundColor: NSColor.black],
                             range: NSRange(location: 0, length: result.length))
        return result
    }

    private static func twoLines(_ readouts: [Readout], showIcons: Bool) -> NSAttributedString {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
        let perRow = Int(ceil(Double(readouts.count) / 2))
        let rows = [Array(readouts.prefix(perRow)), Array(readouts.dropFirst(perRow))]

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .left
        paragraph.lineSpacing = 0
        paragraph.maximumLineHeight = 10
        paragraph.minimumLineHeight = 10

        let result = NSMutableAttributedString()
        for (rowIndex, row) in rows.enumerated() where !row.isEmpty {
            if rowIndex > 0 { result.append(NSAttributedString(string: "\n")) }
            for (index, readout) in row.enumerated() {
                if index > 0 { result.append(NSAttributedString(string: " ")) }
                append(readout, to: result, font: font, showIcons: showIcons)
            }
        }
        result.addAttributes([.font: font, .paragraphStyle: paragraph, .foregroundColor: NSColor.black],
                             range: NSRange(location: 0, length: result.length))
        return result
    }

    private static func append(_ readout: Readout, to string: NSMutableAttributedString,
                               font: NSFont, showIcons: Bool) {
        if showIcons, let image = symbolImage(readout.symbol, pointSize: font.pointSize) {
            let attachment = NSTextAttachment()
            attachment.image = image
            // Nudge the glyph down so it sits on the text baseline.
            attachment.bounds = CGRect(x: 0, y: font.descender * 0.6,
                                       width: image.size.width, height: image.size.height)
            string.append(NSAttributedString(attachment: attachment))
            string.append(NSAttributedString(string: " "))
        } else {
            string.append(NSAttributedString(string: readout.prefix))
        }
        string.append(NSAttributedString(string: readout.value))
    }

    private static func symbolImage(_ name: String, pointSize: CGFloat) -> NSImage? {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        let configured = image.withSymbolConfiguration(
            .init(pointSize: pointSize, weight: .medium, scale: .small)
        )
        configured?.isTemplate = true
        return configured
    }

    // MARK: - Values

    private struct Readout {
        let symbol: String
        let prefix: String
        let value: String
    }

    private static func readout(for item: MenuBarItem, monitor: SystemMonitor) -> Readout {
        let unit = Preferences.shared.temperatureUnit
        switch item {
        case .cpuUsage:
            return Readout(symbol: "cpu", prefix: "CPU ", value: Format.percent(monitor.cpu.total))
        case .cpuTemperature:
            let value = monitor.cpuTemperature.map { Format.temperature($0.average, unit: unit) } ?? "—"
            return Readout(symbol: "thermometer.medium", prefix: "", value: value)
        case .gpuUsage:
            return Readout(symbol: "cube.transparent", prefix: "GPU ", value: Format.percent(monitor.gpu.utilisation))
        case .gpuTemperature:
            let value = monitor.gpuTemperature.map { Format.temperature($0.average, unit: unit) } ?? "—"
            return Readout(symbol: "thermometer.low", prefix: "GPU ", value: value)
        case .memoryUsage:
            return Readout(symbol: "memorychip", prefix: "RAM ", value: Format.bytes(monitor.memory.used, compact: true))
        case .networkRates:
            let down = shortRate(monitor.network.downloadRate)
            let up = shortRate(monitor.network.uploadRate)
            return Readout(symbol: "arrow.up.arrow.down", prefix: "", value: "\(down)↓ \(up)↑")
        case .fanSpeed:
            // "off" is a real state on Apple silicon laptops; "—" means no fan.
            guard let fastest = monitor.fans.map(\.actual).max() else {
                return Readout(symbol: "fan", prefix: "", value: "—")
            }
            return Readout(symbol: "fan", prefix: "",
                           value: fastest < 1 ? "off" : String(format: "%.0f", fastest))
        case .batteryLevel:
            return Readout(symbol: "battery.100", prefix: "", value: Format.percent(monitor.battery.charge))
        case .systemPower:
            let value = monitor.systemPower.map { String(format: "%.1fW", $0) } ?? "—"
            return Readout(symbol: "bolt", prefix: "", value: value)
        }
    }

    /// Very tight rate format — the menu bar has no room for "1.2 MB/s".
    private static func shortRate(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond.isFinite, bytesPerSecond >= 1024 else { return "0K" }
        let units: [(Double, String)] = [(1_073_741_824, "G"), (1_048_576, "M"), (1024, "K")]
        for (divisor, suffix) in units where bytesPerSecond >= divisor {
            let value = bytesPerSecond / divisor
            return value >= 10 ? String(format: "%.0f%@", value, suffix) : String(format: "%.1f%@", value, suffix)
        }
        return "0K"
    }
}
