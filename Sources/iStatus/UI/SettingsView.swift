import SwiftUI

struct SettingsView: View {
    @ObservedObject var preferences: Preferences
    @State private var launchAtLogin = Preferences.shared.launchAtLogin

    private let intervals: [Double] = [0.5, 1, 2, 3, 5, 10]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Settings").font(.system(size: 13, weight: .semibold))
                Spacer()
            }
            .padding(12)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    section("Menu bar") {
                        Text("Pick what appears next to the icon. At least one stays on.")
                            .font(.system(size: 10)).foregroundStyle(.secondary)

                        ForEach(MenuBarItem.allCases) { item in
                            Toggle(isOn: Binding(
                                get: { preferences.isEnabled(item) },
                                set: { _ in preferences.toggle(item) }
                            )) {
                                Label(item.label, systemImage: item.symbol)
                                    .font(.system(size: 11))
                            }
                            .toggleStyle(.checkbox)
                        }

                        Divider().padding(.vertical, 2)
                        Toggle("Show icons beside each readout", isOn: $preferences.showMenuBarIcons)
                            .toggleStyle(.checkbox).font(.system(size: 11))
                        Toggle("Compact layout (single line)", isOn: $preferences.compactMenuBar)
                            .toggleStyle(.checkbox).font(.system(size: 11))
                    }

                    section("Sampling") {
                        Picker("Refresh every", selection: $preferences.refreshInterval) {
                            ForEach(intervals, id: \.self) { value in
                                Text(value < 1 ? "\(String(format: "%g", value)) seconds" : "\(String(format: "%g", value)) second\(value == 1 ? "" : "s")")
                                    .tag(value)
                            }
                        }
                        .font(.system(size: 11))
                        Text("Faster refresh costs a little more energy. Detailed panels only sample while the window is open.")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    section("Display") {
                        Picker("Temperature", selection: $preferences.temperatureUnit) {
                            ForEach(TemperatureUnit.allCases) { unit in
                                Text(unit.label).tag(unit)
                            }
                        }
                        .pickerStyle(.segmented)
                        .font(.system(size: 11))

                        Toggle("Show every sensor, not just the top ones", isOn: $preferences.showAllSensors)
                            .toggleStyle(.checkbox).font(.system(size: 11))
                    }

                    section("Startup") {
                        Toggle("Launch iStatus at login", isOn: Binding(
                            get: { launchAtLogin },
                            set: { newValue in
                                preferences.launchAtLogin = newValue
                                launchAtLogin = preferences.launchAtLogin
                            }
                        ))
                        .toggleStyle(.checkbox).font(.system(size: 11))

                        if launchAtLogin != Preferences.shared.launchAtLogin {
                            Text("macOS may ask you to approve this in System Settings › General › Login Items.")
                                .font(.system(size: 10)).foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(12)
            }
        }
        .frame(width: 340, height: 520)
    }

    @ViewBuilder
    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .kerning(0.5)
            content()
        }
    }
}
