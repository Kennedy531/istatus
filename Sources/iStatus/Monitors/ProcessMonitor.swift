import Foundation

struct ProcessInfo_: Identifiable, Hashable {
    let pid: Int32
    let name: String
    let cpu: Double        // percent of one core
    let memory: UInt64     // resident bytes
    var id: Int32 { pid }
}

/// Top processes by CPU and by memory.
///
/// Backed by `ps` rather than libproc: reading another process's task port
/// requires entitlements this app deliberately doesn't ask for.
final class ProcessMonitor {
    private var cachedByCPU: [ProcessInfo_] = []
    private var cachedByMemory: [ProcessInfo_] = []
    private var lastSampled: Date = .distantPast
    private var isRunning = false
    private let queue = DispatchQueue(label: "com.istatus.processes", qos: .utility)

    var topByCPU: [ProcessInfo_] { cachedByCPU }
    var topByMemory: [ProcessInfo_] { cachedByMemory }

    /// Refreshes at most every `minimumInterval` seconds, off the main thread.
    func refresh(limit: Int = 6, minimumInterval: TimeInterval = 2.5, completion: @escaping () -> Void) {
        guard !isRunning, Date().timeIntervalSince(lastSampled) >= minimumInterval else { return }
        isRunning = true

        queue.async { [weak self] in
            let processes = Self.snapshot()
            let byCPU = Array(processes.sorted { $0.cpu > $1.cpu }.prefix(limit))
            let byMemory = Array(processes.sorted { $0.memory > $1.memory }.prefix(limit))

            DispatchQueue.main.async {
                guard let self else { return }
                self.cachedByCPU = byCPU
                self.cachedByMemory = byMemory
                self.lastSampled = Date()
                self.isRunning = false
                completion()
            }
        }
    }

    private static func snapshot() -> [ProcessInfo_] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-Aceo", "pid=,pcpu=,rss=,comm="]

        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice

        do { try task.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()

        guard let output = String(data: data, encoding: .utf8) else { return [] }
        let selfPID = ProcessInfo.processInfo.processIdentifier

        return output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard fields.count == 4,
                  let pid = Int32(fields[0]),
                  let cpu = Double(fields[1]),
                  let residentKB = UInt64(fields[2]),
                  pid != selfPID else { return nil }
            let name = fields[3].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return nil }
            return ProcessInfo_(pid: pid, name: name, cpu: cpu, memory: residentKB * 1024)
        }
    }
}
