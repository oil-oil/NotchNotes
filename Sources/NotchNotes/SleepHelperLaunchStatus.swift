import Foundation
import SleepGuardCore

enum SleepHelperLaunchStatus {
    // launchctl's diagnostic format can change. An unknown report must leave
    // registration intact. Only accept this specific job's own EX_CONFIG.
    static func reportsConfigurationFailure(_ report: String) -> Bool {
        let lines = report.components(separatedBy: "\n")
        return lines.first == "system/\(SleepGuardService.identifier) = {" &&
            lines.contains("\tparent bundle identifier = \(SleepGuardService.appIdentifier)") &&
            lines.contains("\tprogram identifier = Contents/Library/LaunchServices/\(SleepGuardService.helperName) (mode: 2)") &&
            lines.contains("\tstate = spawn scheduled") &&
            lines.contains("\tlast exit code = 78: EX_CONFIG")
    }

    static func configurationFailed() async -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["print", "system/\(SleepGuardService.identifier)"]
        // Spool via an anonymous temporary file so output never blocks the child.
        guard let file = tmpfile() else { return false }
        defer { fclose(file) }
        let output = FileHandle(fileDescriptor: fileno(file), closeOnDealloc: false)
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let deadline = ContinuousClock.now + .seconds(2)
            while process.isRunning {
                guard ContinuousClock.now < deadline, !Task.isCancelled else {
                    process.terminate()
                    return false
                }
                try await Task.sleep(for: .milliseconds(25))
            }
            guard process.terminationStatus == 0 else { return false }
            try output.seek(toOffset: 0)
            let data = try output.read(upToCount: 64 * 1024) ?? Data()
            return reportsConfigurationFailure(String(decoding: data, as: UTF8.self))
        } catch {
            if process.isRunning { process.terminate() }
            return false
        }
    }
}
