import AppKit
import ServiceManagement

let launchArguments = CommandLine.arguments
if let workerIndex = launchArguments.firstIndex(of: "--fan-control-worker"),
   workerIndex + 2 < launchArguments.count,
   let parentPID = Int32(launchArguments[workerIndex + 2]) {
    let status = FanControlWorker.run(commandPath: launchArguments[workerIndex + 1], parentPID: parentPID)
    exit(status)
}

// `iStatus --login-item [on|off|status]`: reads or changes the launch-at-login
// registration and exits. Registration is tied to the calling bundle, so this
// has to run from inside the app rather than from a helper script; the flag
// exists so it can be set without opening the panel and clicking the toggle.
if let flagIndex = launchArguments.firstIndex(of: "--login-item") {
    let next = flagIndex + 1
    let requested = next < launchArguments.count && !launchArguments[next].hasPrefix("--")
        ? launchArguments[next] : "status"
    let service = SMAppService.mainApp

    func fail(_ message: String, code: Int32) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(code)
    }

    do {
        switch requested {
        case "on":
            if service.status != .enabled { try service.register() }
        case "off":
            if service.status == .enabled { try service.unregister() }
        case "status":
            break
        default:
            fail("usage: iStatus --login-item [on|off|status]", code: 2)
        }
    } catch {
        fail("could not update the login item: \(error.localizedDescription)", code: 1)
    }

    let state: String
    switch SMAppService.mainApp.status {
    case .enabled:        state = "enabled"
    case .notRegistered:  state = "not registered"
    case .notFound:       state = "not found"
    case .requiresApproval: state = "requires approval in System Settings > General > Login Items"
    @unknown default:     state = "unknown"
    }
    print("launch at login: \(state)")
    exit(0)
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
