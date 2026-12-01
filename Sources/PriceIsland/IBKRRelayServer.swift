import Foundation
import Observation

@MainActor @Observable
final class IBKRRelayServer {
    static let shared = IBKRRelayServer()

    private(set) var code: String?
    private(set) var starting = false
    private(set) var failed = false
    @ObservationIgnored private var process: Process?

    func start(port: Int) {
        guard process == nil, let script = Bundle.main.url(forResource: "ibkr_relay", withExtension: "py") else {
            failed = true
            return
        }
        starting = true
        failed = false
        let task = Process()
        task.executableURL = IBKRMarket.pythonExecutable
        task.arguments = ["-E", "-B", script.path, String(port), String(ProcessInfo.processInfo.processIdentifier)]
        let output = Pipe()
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        task.terminationHandler = { [weak self] ended in
            Task { @MainActor in
                guard let self, self.process === ended else { return }
                self.failed = true
                self.starting = false
                self.code = nil
                self.process = nil
            }
        }
        do {
            try task.run()
            process = task
        } catch {
            failed = true
            starting = false
            return
        }
        let reader = output.fileHandleForReading
        Task {
            let line = await Task.detached(priority: .utility) {
                String(data: reader.availableData, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }.value
            guard process === task else { return }
            starting = false
            guard let line, IBKRRelayPairing(code: line) != nil else {
                stop()
                failed = true
                return
            }
            code = line
        }
    }

    func stop() {
        let running = process
        process = nil
        code = nil
        starting = false
        if running?.isRunning == true { running?.terminate() }
    }
}
