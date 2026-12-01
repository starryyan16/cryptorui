import Foundation

enum MacPriceAlertTimer {
    static let enabledKey = "PriceIsland.clockTimerEnabled"
    static let shortcutName = "cryptorui 到价计时器"

    static func startIfEnabled(defaults: UserDefaults = .standard,
                               launch: ([String]) throws -> Void = launchShortcut) {
        guard defaults.bool(forKey: enabledKey) else { return }
        do {
            try launch(["run", shortcutName])
        } catch {
            NSLog("Could not start price alert timer: %@", error.localizedDescription)
        }
    }

    private static func launchShortcut(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { process in
            if process.terminationStatus != 0 {
                NSLog("Price alert timer shortcut exited with status %d", process.terminationStatus)
            }
        }
        try process.run()
    }
}
