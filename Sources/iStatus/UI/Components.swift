import SwiftUI

// MARK: - Container

struct Card<Content: View>: View {
    let title: String
    let symbol: String
    var accessory: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .kerning(0.5)
                Spacer(minLength: 4)
                if let accessory {
                    Text(accessory)
                        .font(.metric(10, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
            }
            content
        }
        .padding(12)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.separator, lineWidth: 1)
        )
    }
}

// MARK: - Readouts

struct MetricRow: View {
    let label: String
    let value: String
    var color: Color = .primary
    var symbol: String?

    var body: some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .frame(width: 12)
            }
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.metric(11, weight: .medium))
                .foregroundStyle(color)
        }
    }
}

struct MeterBar: View {
    let fraction: Double
    var color: Color = .accentColor
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule()
                    .fill(color.gradient)
                    .frame(width: max(0, geometry.size.width * fraction.clamped(to: 0...1)))
            }
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.25), value: fraction)
    }
}

/// A single bar built from several stacked segments, e.g. the memory breakdown.
struct SegmentedBar: View {
    struct Segment: Identifiable {
        let id = UUID()
        let fraction: Double
        let color: Color
        let label: String
    }

    let segments: [Segment]
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 1) {
                ForEach(segments) { segment in
                    Rectangle()
                        .fill(segment.color.gradient)
                        .frame(width: max(0, geometry.size.width * segment.fraction.clamped(to: 0...1)))
                }
                Rectangle().fill(Theme.track)
            }
            .clipShape(Capsule())
        }
        .frame(height: height)
    }
}

struct Sparkline: View {
    let values: [Double]
    var color: Color = .accentColor
    /// Fixed upper bound; when nil the line auto-scales to its own peak.
    var maximum: Double?
    var height: CGFloat = 34

    var body: some View {
        GeometryReader { geometry in
            let points = plot(in: geometry.size)
            ZStack {
                if points.count >= 2 {
                    // Filled area under the line, then the line itself on top.
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: geometry.size.height))
                        path.addLines(points)
                        path.addLine(to: CGPoint(x: points[points.count - 1].x, y: geometry.size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [color.opacity(0.35), color.opacity(0.02)],
                                         startPoint: .top, endPoint: .bottom))

                    Path { path in path.addLines(points) }
                        .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .frame(height: height)
        .background(Theme.track.opacity(0.4), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    private func plot(in size: CGSize) -> [CGPoint] {
        guard values.count >= 2 else { return [] }
        let ceiling = max(maximum ?? (values.max() ?? 1), 0.0001)
        let step = size.width / CGFloat(values.count - 1)
        return values.enumerated().map { index, value in
            let normalised = (value / ceiling).clamped(to: 0...1)
            return CGPoint(x: CGFloat(index) * step, y: size.height - CGFloat(normalised) * size.height)
        }
    }
}

struct RingGauge: View {
    let fraction: Double
    let value: String
    var caption: String?
    var color: Color = .accentColor
    var diameter: CGFloat = 68

    var body: some View {
        ZStack {
            Circle().stroke(Theme.track, lineWidth: 7)
            Circle()
                .trim(from: 0, to: fraction.clamped(to: 0...1))
                .stroke(color.gradient, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.3), value: fraction)
            VStack(spacing: 0) {
                Text(value).font(.metric(15, weight: .semibold))
                if let caption {
                    Text(caption)
                        .font(.system(size: 8, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: diameter, height: diameter)
    }
}

/// One small bar per logical core.
struct CoreGrid: View {
    let cores: [Double]
    var performanceCoreCount: Int = 0

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(cores.enumerated()), id: \.offset) { index, load in
                VStack(spacing: 2) {
                    GeometryReader { geometry in
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(Theme.loadColor(load).gradient)
                                .frame(height: max(1, geometry.size.height * load.clamped(to: 0...1)))
                        }
                    }
                    .frame(height: 26)
                    .background(Theme.track, in: RoundedRectangle(cornerRadius: 1.5))
                    // Efficiency cores are listed after performance cores.
                    Text(performanceCoreCount > 0 && index >= performanceCoreCount ? "e" : "\(index + 1)")
                        .font(.system(size: 7, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }
}

struct ProcessRow: View {
    let process: ProcessInfo_
    let trailing: String
    let fraction: Double
    var color: Color = .accentColor

    var body: some View {
        HStack(spacing: 8) {
            Text(process.name)
                .font(.system(size: 11))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 6)
            MeterBar(fraction: fraction, color: color, height: 4)
                .frame(width: 46)
            Text(trailing)
                .font(.metric(10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .trailing)
        }
    }
}
