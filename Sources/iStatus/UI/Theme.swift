import SwiftUI

enum Theme {
    static let cardBackground = Color(nsColor: .controlBackgroundColor).opacity(0.55)
    static let separator = Color.primary.opacity(0.08)
    static let secondaryText = Color.secondary
    static let track = Color.primary.opacity(0.10)

    static let panelWidth: CGFloat = 380
    static let panelMaxHeight: CGFloat = 620

    /// Green below 60%, amber to 85%, red above — the usual load ramp.
    static func loadColor(_ fraction: Double) -> Color {
        switch fraction {
        case ..<0.60: return .green
        case ..<0.85: return .orange
        default: return .red
        }
    }

    /// Silicon runs hot by design; only flag genuinely high die temperatures.
    static func temperatureColor(_ celsius: Double) -> Color {
        switch celsius {
        case ..<60: return .green
        case ..<80: return .yellow
        case ..<95: return .orange
        default: return .red
        }
    }

    static func batteryColor(_ fraction: Double, charging: Bool) -> Color {
        if charging { return .green }
        switch fraction {
        case ..<0.10: return .red
        case ..<0.20: return .orange
        default: return .primary
        }
    }
}

extension Font {
    /// Tabular digits keep readouts from jittering as values change.
    static func metric(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
}
