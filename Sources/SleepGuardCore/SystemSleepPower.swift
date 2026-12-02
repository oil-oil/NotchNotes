import Darwin
import Foundation
import OSLog

public struct SystemSleepPower: SleepPowerControlling {
    private let executable: URL

    public init(executable: URL = URL(fileURLWithPath: "/usr/bin/pmset")) {
        self.executable = executable
    }

    public func isSleepDisabled() throws -> Bool {
        let report = try run(["-g"])
        guard let disabled = SleepGuardPowerState.reportedDisabledState(in: report) else {
            throw SleepGuardFailure("macOS returned an unreadable sleep setting.")
        }
        return disabled
    }

    public func setSleepDisabled(_ disabled: Bool) throws {
        _ = try run(["-a", "disablesleep", disabled ? "1" : "0"])
    }

    private func run(_ arguments: [String]) throws -> String {
        // A watchdog has no AppKit event loop to drain temporary Foundation
        // objects. Keep their lifetime bounded even during repeated failures.
        try autoreleasepool { try runCommand(arguments) }
    }

    private func runCommand(_ arguments: [String]) throws -> String {
        let process = Process()
        let output = Pipe()
        // Reading EOF and waiting for the child do not close our read end.
        // FileHandle.close() also safely tracks an end Foundation already closed;
        // never close its raw descriptor a second time (it may have been reused).
        defer {
            try? output.fileHandleForReading.close()
            try? output.fileHandleForWriting.close()
        }
        let started = ProcessInfo.processInfo.systemUptime
        var stage = "create pipe"
        defer {
            let elapsed = ProcessInfo.processInfo.systemUptime - started
            if elapsed >= 1 {
                Logger(subsystem: SleepGuardService.identifier, category: "PowerCommand").notice(
                    "Slow power command elapsed=\(elapsed) stage=\(stage, privacy: .public) arguments=\(arguments.joined(separator: " "), privacy: .public)"
                )
            }
        }
        do {
            guard output.fileHandleForReading.fileDescriptor >= 0,
                  output.fileHandleForWriting.fileDescriptor >= 0 else {
                throw SleepGuardFailure("Couldn’t create the macOS power command connection.")
            }
            process.executableURL = executable
            process.arguments = arguments
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            let fd = output.fileHandleForReading.fileDescriptor
            let flags = fcntl(fd, F_GETFL)
            guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            stage = "launch"
            try process.run()
            stage = "collect output"
            do {
                return try collectOutput(from: fd, process: process)
            } catch {
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                    let deadline = ProcessInfo.processInfo.systemUptime + SleepGuardTiming.workerKill
                    while process.isRunning, ProcessInfo.processInfo.systemUptime < deadline {
                        Thread.sleep(forTimeInterval: 0.01)
                    }
                }
                throw error
            }
        } catch {
            let failure = error as NSError
            // The size query allocates no new descriptors, including at exhaustion.
            let descriptorBytes = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, nil, 0)
            var descriptorBuffer = [UInt8](repeating: 0, count: max(0, Int(descriptorBytes)) + 32 * MemoryLayout<proc_fdinfo>.stride)
            let actualBytes = descriptorBuffer.withUnsafeMutableBytes {
                proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count))
            }
            let descriptors = actualBytes > 0 ? Int(actualBytes) / MemoryLayout<proc_fdinfo>.stride : -1
            Logger(subsystem: SleepGuardService.identifier, category: "PowerCommand").error(
                "Power command failed stage=\(stage, privacy: .public) arguments=\(arguments.joined(separator: " "), privacy: .public) domain=\(failure.domain, privacy: .public) code=\(failure.code) descriptors=\(descriptors) message=\(failure.localizedDescription, privacy: .public)"
            )
            throw error
        }
    }

    private func collectOutput(from fd: Int32, process: Process) throws -> String {
        let deadline = ProcessInfo.processInfo.systemUptime + SleepGuardTiming.command
        var buffer = [UInt8](repeating: 0, count: 8192)
        var data = Data()
        var reachedEOF = false
        while ProcessInfo.processInfo.systemUptime < deadline {
            if !reachedEOF {
                let count = read(fd, &buffer, buffer.count)
                if count > 0 {
                    guard data.count + count <= 1024 * 1024 else {
                        throw SleepGuardFailure("The macOS power command returned too much output.")
                    }
                    data.append(contentsOf: buffer.prefix(count))
                    continue
                }
                if count < 0 && errno != EAGAIN && errno != EINTR {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                reachedEOF = count == 0
            }
            if reachedEOF && !process.isRunning {
                guard process.terminationStatus == 0 else {
                    throw SleepGuardFailure("The macOS power setting couldn’t be changed.")
                }
                return String(decoding: data, as: UTF8.self)
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
        throw SleepGuardFailure("The macOS power command timed out.", code: .timedOut)
    }
}
