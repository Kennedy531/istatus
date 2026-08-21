import AppKit

let launchArguments = CommandLine.arguments
if let workerIndex = launchArguments.firstIndex(of: "--fan-control-worker"),
   workerIndex + 2 < launchArguments.count,
   let parentPID = Int32(launchArguments[workerIndex + 2]) {
    let status = FanControlWorker.run(commandPath: launchArguments[workerIndex + 1], parentPID: parentPID)
    exit(status)
}

// A menu bar accessory: no Dock icon, no main window.
// Top-level code already runs on the main thread; assert that for the compiler.
MainActor.assumeIsolated {
    let arguments = launchArguments

    if arguments.contains("--selftest") {
        // Accessory rather than prohibited: creating a status item to capture
        // it needs a real menu bar connection.
        NSApplication.shared.setActivationPolicy(.accessory)
        let outputIndex = arguments.firstIndex(of: "--selftest").map { $0 + 1 }
        let output = outputIndex.flatMap { $0 < arguments.count && !arguments[$0].hasPrefix("--") ? arguments[$0] : nil }
        SelfTest.run(outputPath: output)
    }

    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    // Held for the process lifetime: NSApplication keeps only a weak delegate.
    objc_setAssociatedObject(application, "iStatusDelegate", delegate, .OBJC_ASSOCIATION_RETAIN)
    application.run()
}
