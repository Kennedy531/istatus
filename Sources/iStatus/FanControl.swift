import AppKit
import Combine
import Darwin
import Foundation

enum FanPreset: String, CaseIterable, Identifiable {
    case automatic
    case half
    case threeQuarter
    case maximum

    var id: String { rawValue }

    var label: String {
        switch self {
        case .automatic: return "Automatic"
        case .half: return "50%"
        case .threeQuarter: return "75%"
        case .maximum: return "Max"
        }
    }

    var fraction: Double? {
        switch self {
        case .automatic: return nil
        case .half: return 0.5
        case .threeQuarter: return 0.75
        case .maximum: return 1
        }
    }
}

/// UI-side coordinator for the privileged fan worker. The worker is launched
/// only after a manual preset is selected and exits as soon as Automatic is
/// selected or the app process disappears.
@MainActor
final class FanControl: ObservableObject {
    static let shared = FanControl()

    @Published private(set) var selected: FanPreset = .automatic
    @Published private(set) var message = "Apple controls fan speed"
    @Published private(set) var isWorking = false
    @Published private(set) var errorMessage: String?

    private var workerProcess: Process?
    private var workerError = Pipe()
    private var commandURL: URL?
    private var statusURL: URL?
    private var workDirectory: URL?
    private var statusTimer: Timer?

    private init() {}

    func select(_ preset: FanPreset) {
        selected = preset
        errorMessage = nil

        guard let fraction = preset.fraction else {
            stopWorker()
            return
        }

        do {
            let wasRunning = workerProcess?.isRunning == true
            try prepareWorkerIfNeeded(initialFraction: fraction)
            try writeCommand("manual:\(fraction)")
            isWorking = true
            message = wasRunning ? "Applying \(preset.label)…" : "Waiting for administrator approval…"
        } catch {
            fail(error.localizedDescription)
        }
    }

    /// The root worker also watches its parent PID, so it can restore automatic
    /// control even when the UI process cannot wait for a reply during quit.
    func shutdown() {
        try? writeCommand("quit")
        statusTimer?.invalidate()
        statusTimer = nil
    }

    private func prepareWorkerIfNeeded(initialFraction: Double) throws {
        if let workerProcess, workerProcess.isRunning { return }

        let directory = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appendingPathComponent("iStatus-fan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory,
                                                withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])

        let command = directory.appendingPathComponent("command")
        let status = directory.appendingPathComponent("status")
        try "manual:\(initialFraction)".write(to: command, atomically: true, encoding: .utf8)

        workDirectory = directory
        commandURL = command
        statusURL = status
        startStatusTimer()
        try launchWorker(commandURL: command)
    }

    private func launchWorker(commandURL: URL) throws {
        guard let executable = Bundle.main.executableURL else {
            throw FanControlError("Could not locate the iStatus executable.")
        }

        let shellCommand = [
            shellQuote(executable.path),
            "--fan-control-worker",
            shellQuote(commandURL.path),
            String(ProcessInfo.processInfo.processIdentifier),
        ].joined(separator: " ")
        let script = "do shell script \(appleScriptLiteral(shellCommand)) with administrator privileges"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        workerError = Pipe()
        process.standardError = workerError
        process.terminationHandler = { [weak self, weak process] finished in
            let data = (finished.standardError as? Pipe)?.fileHandleForReading.readDataToEndOfFile() ?? Data()
            let detail = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async {
                guard let self, let process, self.workerProcess === process else { return }
                self.workerProcess = nil
                if finished.terminationStatus != 0, self.selected != .automatic {
                    let cancelled = detail?.localizedCaseInsensitiveContains("cancel") == true
                    // The worker's own reason beats osascript's "The command
                    // exited with a non-zero status."
                    self.fail(cancelled ? "Administrator approval was cancelled." :
                                (self.workerErrorStatus() ?? detail ?? "Fan control could not start."))
                } else if self.selected == .automatic {
                    self.finishAutomatic()
                }
            }
        }
        try process.run()
        workerProcess = process
    }

    private func stopWorker() {
        guard commandURL != nil else {
            finishAutomatic()
            return
        }
        isWorking = true
        message = "Returning control to Apple…"
        do {
            try writeCommand("quit")
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func writeCommand(_ command: String) throws {
        guard let commandURL else { return }
        try command.write(to: commandURL, atomically: true, encoding: .utf8)
    }

    private func startStatusTimer() {
        statusTimer?.invalidate()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.readWorkerStatus() }
        }
    }

    private func readWorkerStatus() {
        guard let statusURL,
              let status = try? String(contentsOf: statusURL, encoding: .utf8) else { return }
        let line = status.trimmingCharacters(in: .whitespacesAndNewlines)

        if line == "automatic" {
            if selected == .automatic { message = "Apple controls fan speed" }
        } else if line.hasPrefix("ready:") {
            isWorking = false
            errorMessage = nil
            message = "Manual \(selected.label) · restored automatically on quit"
        } else if line.hasPrefix("failsafe:") {
            isWorking = false
            errorMessage = nil
            message = "High temperature detected · temporarily running at maximum"
        } else if line.hasPrefix("error:") {
            fail(String(line.dropFirst("error:".count)))
        }
    }

    private func workerErrorStatus() -> String? {
        guard let statusURL,
              let line = try? String(contentsOf: statusURL, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
              line.hasPrefix("error:") else { return nil }
        return String(line.dropFirst("error:".count))
    }

    private func finishAutomatic() {
        selected = .automatic
        isWorking = false
        errorMessage = nil
        message = "Apple controls fan speed"
        statusTimer?.invalidate()
        statusTimer = nil
        cleanupFiles()
    }

    private func fail(_ detail: String) {
        selected = .automatic
        isWorking = false
        errorMessage = detail
        message = "Apple controls fan speed"
        statusTimer?.invalidate()
        statusTimer = nil
        cleanupFiles()
    }

    private func cleanupFiles() {
        if let workDirectory { try? FileManager.default.removeItem(at: workDirectory) }
        workDirectory = nil
        commandURL = nil
        statusURL = nil
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func appleScriptLiteral(_ value: String) -> String {
        "\"" + value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

private struct FanControlError: LocalizedError {
    let errorDescription: String?
    init(_ description: String) { errorDescription = description }
}

// MARK: - Privileged worker

/// Runs in a separate root process started through macOS's administrator
/// prompt. It continuously owns manual mode, handles sleep/wake reclamation,
/// and returns every fan it touched to automatic mode before exiting.
enum FanControlWorker {
    static func run(commandPath: String, parentPID: Int32) -> Int32 {
        let commandURL = URL(fileURLWithPath: commandPath).standardizedFileURL
        let directoryURL = commandURL.deletingLastPathComponent()
        let statusURL = directoryURL.appendingPathComponent("status")

        // /tmp is a symlink to /private/tmp, and standardizedFileURL drops the
        // /private prefix whenever the path resolves to a file that exists — as
        // the command file always does by the time the worker starts. Accept
        // either spelling; both name the same directory.
        let parentPath = directoryURL.deletingLastPathComponent().path
        guard commandURL.lastPathComponent == "command",
              parentPath == "/private/tmp" || parentPath == "/tmp",
              directoryURL.lastPathComponent.hasPrefix("iStatus-fan-"),
              parentPID > 1 else { return 2 }
        guard geteuid() == 0 else {
            writeStatus("error:Administrator access is required.", to: statusURL)
            return 1
        }

        let hardware = FanHardwareController()
        guard hardware.fanCount > 0 else {
            writeStatus("error:This Mac does not report a controllable fan.", to: statusURL)
            return 3
        }

        // An error line has to outlive the exit. Overwriting it with "automatic"
        // left the UI with nothing but osascript's generic non-zero status.
        var failed = false
        defer {
            hardware.restoreAutomatic()
            if !failed { writeStatus("automatic", to: statusURL) }
        }

        var activeFraction: Double?
        var lastApplied = Date.distantPast
        var missedReads = 0

        while parentIsAlive(parentPID) {
            // The app removes this file when it gives up on the worker. Without
            // it nobody can ask for automatic control any more, so hand the fans
            // back rather than hold them until the app quits. A few misses are
            // tolerated in case one read fails.
            guard let contents = try? String(contentsOf: commandURL, encoding: .utf8) else {
                missedReads += 1
                if missedReads >= 5 { return 0 }
                usleep(200_000)
                continue
            }
            missedReads = 0
            let command = contents.trimmingCharacters(in: .whitespacesAndNewlines)

            if command == "quit" { return 0 }
            if command.hasPrefix("manual:"),
               let fraction = Double(command.dropFirst("manual:".count)),
               (0.5...1).contains(fraction) {
                let needsRefresh = activeFraction != fraction || Date().timeIntervalSince(lastApplied) >= 2
                if needsRefresh {
                    do {
                        let failSafe = try hardware.apply(fraction: fraction)
                        activeFraction = fraction
                        lastApplied = Date()
                        writeStatus(failSafe ? "failsafe:maximum" : "ready:\(fraction)", to: statusURL)
                    } catch {
                        failed = true
                        writeStatus("error:\(error.localizedDescription)", to: statusURL)
                        return 4
                    }
                }
            }
            usleep(200_000)
        }

        return 0
    }

    private static func parentIsAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    private static func writeStatus(_ status: String, to url: URL) {
        try? status.write(to: url, atomically: true, encoding: .utf8)
        _ = chmod(url.path, 0o644)
    }
}

private final class FanHardwareController {
    let fanCount: Int

    private let smc = SMC.shared
    private let registry = SensorRegistry.shared
    private var modeKeys: [String] = []
    private var usesIntelForceMask = false
    private var unlockedThermalManager = false
    private var touched = false
    private var failSafeActive = false

    init() {
        fanCount = max(0, min(Int(smc.read("FNum") ?? 0), 8))
        modeKeys = (0..<fanCount).compactMap { index in
            for key in ["F\(index)Md", "F\(index)md"] where smc.read(key) != nil { return key }
            return nil
        }
        usesIntelForceMask = modeKeys.count != fanCount && smc.read("FS! ") != nil
    }

    /// Returns true when the temperature fail-safe overrode the requested
    /// preset. It never lowers a target beneath half of the fan's own range.
    func apply(fraction requestedFraction: Double) throws -> Bool {
        registry.refresh()
        let temperatures = registry.sensors
            .filter { $0.kind == .temperature }
            .map(\.value)
        guard let hottest = temperatures.max() else {
            throw FanControlError("No temperature sensor is available for the safety limit.")
        }
        if hottest >= 90 { failSafeActive = true }
        if hottest > 0, hottest <= 85 { failSafeActive = false }
        let fraction = failSafeActive ? 1 : requestedFraction.clamped(to: 0.5...1)

        if usesIntelForceMask {
            try enableIntelManualMode()
        } else {
            guard modeKeys.count == fanCount else {
                throw FanControlError("This Mac's fan mode is not supported.")
            }
            for key in modeKeys { try enableAppleSiliconManualMode(key) }
        }

        for index in 0..<fanCount {
            guard let minimum = smc.read("F\(index)Mn"),
                  let maximum = smc.read("F\(index)Mx"), maximum > minimum else {
                throw FanControlError("Fan \(index + 1) did not report a valid speed range.")
            }
            let target = minimum + (maximum - minimum) * fraction
            touched = true
            guard smc.write("F\(index)Tg", value: target) else {
                throw FanControlError("The SMC rejected fan \(index + 1)'s target speed.")
            }
        }
        return failSafeActive
    }

    func restoreAutomatic() {
        guard touched else { return }

        if usesIntelForceMask {
            let current = Int(smc.read("FS! ") ?? 0)
            let touchedBits = (1 << fanCount) - 1
            _ = smc.write("FS! ", value: Double(current & ~touchedBits))
        } else {
            for key in modeKeys { _ = smc.write(key, value: 0) }
            if unlockedThermalManager { _ = smc.write("Ftst", value: 0) }
        }
        touched = false
    }

    private func enableAppleSiliconManualMode(_ key: String) throws {
        if Int(smc.read(key) ?? -1) == 1 { return }
        if smc.write(key, value: 1) {
            touched = true
            // The SMC acknowledges the write at once but applies the mode on its
            // next control cycle: on an M1 Pro it still reads 0 after 100 ms and
            // 1 about a second later. Reading back immediately mistook every
            // successful write for a refusal.
            if waitForManualMode(key, timeout: 2.5) { return }
        }

        // Later machines keep the fans under thermalmonitord until Ftst is set.
        // Machines without the key have no further way to release them.
        guard smc.read("Ftst") != nil else {
            throw FanControlError("macOS kept this fan under system control.")
        }

        // Sleep/wake can clear Ftst while this worker remains alive, so probe
        // the hardware rather than trusting the state from the first unlock.
        if !unlockedThermalManager || Int(smc.read("Ftst") ?? 0) != 1 {
            guard smc.write("Ftst", value: 1) else {
                throw FanControlError("macOS did not release automatic fan control.")
            }
            unlockedThermalManager = true
            touched = true
            usleep(3_000_000)
        }

        for _ in 0..<12 {
            if smc.write(key, value: 1) {
                touched = true
                if waitForManualMode(key, timeout: 0.5) { return }
            } else {
                usleep(500_000)
            }
        }
        throw FanControlError("macOS kept this fan under system control.")
    }

    private func waitForManualMode(_ key: String, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if Int(smc.read(key) ?? -1) == 1 { return true }
            usleep(50_000)
        } while Date() < deadline
        return false
    }

    private func enableIntelManualMode() throws {
        let current = Int(smc.read("FS! ") ?? 0)
        let mask = current | ((1 << fanCount) - 1)
        touched = true
        guard smc.write("FS! ", value: Double(mask)) else {
            throw FanControlError("The SMC rejected manual fan mode.")
        }
    }
}
