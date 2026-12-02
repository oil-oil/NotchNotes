import Foundation
import Security

public enum SleepGuardService {
    public static let appIdentifier = "io.github.oiloil.NotchNotes"
    public static let identifier = "io.github.oiloil.NotchNotes.SleepGuard"
    public static let plistName = identifier + ".plist"
    public static let helperName = "NotchNotesSleepHelper"
    public static let leaseDuration = SleepGuardTiming.leaseDuration

    // Derive the requirement from the bundled peer, including its signing anchor
    // (or exact cdhash for ad-hoc builds). Never trust an identifier alone or a PID.
    public static func signingRequirement(
        for executable: URL,
        expectedIdentifier: String = identifier,
        sameSignerAs trustedExecutable: URL? = nil
    ) throws -> String {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        var text: CFString?
        guard SecStaticCodeCreateWithPath(executable as CFURL, [], &code) == errSecSuccess,
              let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), nil) == errSecSuccess,
              SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess,
              let requirement,
              SecRequirementCopyString(requirement, [], &text) == errSecSuccess,
              let text else {
            throw SleepGuardFailure("The keep-awake helper’s code signature couldn’t be verified. Reinstall NotchNotes.")
        }
        let info = try signingInfo(for: executable)
        guard info[kSecCodeInfoIdentifier] as? String == expectedIdentifier else {
            throw SleepGuardFailure("The keep-awake connection has an unexpected signing identity.")
        }
        if let trustedExecutable {
            let trusted = try signingInfo(for: trustedExecutable)
            guard info[kSecCodeInfoTeamIdentifier] as? String == trusted[kSecCodeInfoTeamIdentifier] as? String else {
                throw SleepGuardFailure("NotchNotes and its helper must be signed by the same developer.")
            }
        }
        return text as String
    }

    private static func signingInfo(for executable: URL) throws -> [CFString: Any] {
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(executable as CFURL, [], &code) == errSecSuccess,
              let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let info = info as? [CFString: Any] else {
            throw SleepGuardFailure("Couldn’t read the keep-awake code signature.")
        }
        return info
    }
}

// Budgets cover serial power commands, not just one subprocess. The lease
// covers consecutive slow renewals plus the heartbeat and delivery margin.
public enum SleepGuardTiming {
    public static let command: TimeInterval = 3
    public static let heartbeat: TimeInterval = 2
    public static let margin: TimeInterval = 2
    public static let journalLock: TimeInterval = 4
    public static let renewalReply = 3 * command + margin // query, repair, verify
    public static let recoveryReply = journalLock + 5 * command + margin // owned + legacy recovery
    public static let startupReply = journalLock + 5 * command + margin // recovery + enable
    public static let workerExit = 2 * command + margin + 1
    public static let workerKill: TimeInterval = 1
    public static let renewalRequest = renewalReply + margin
    public static let recoveryRequest = workerExit + workerKill + recoveryReply + workerExit + margin
    public static let startupRequest = workerExit + workerKill + startupReply + renewalReply + margin
    public static let leaseDuration = heartbeat + 2 * renewalReply + margin
}

@objc public protocol SleepGuardXPC {
    func ping(withReply reply: @escaping @Sendable (Bool, String?) -> Void)
    func begin(withReply reply: @escaping @Sendable (Bool, String?) -> Void)
    func renew(withReply reply: @escaping @Sendable (Bool, String?) -> Void)
    func recoverOwnedSleep(withReply reply: @escaping @Sendable (Bool, String?) -> Void)
    func recoverLegacySleep(withReply reply: @escaping @Sendable (Bool, String?) -> Void)
}

public enum SleepGuardFailureCode: String, Codable, Sendable {
    case operationFailed, alreadyDisabled, powerConflict, sessionExpired
    case workerExited, timedOut
}

public struct SleepGuardFailure: Error, LocalizedError, Sendable, Codable {
    public let message: String
    public let code: SleepGuardFailureCode
    public init(_ message: String, code: SleepGuardFailureCode = .operationFailed) {
        self.message = message
        self.code = code
    }
    public var errorDescription: String? { message }

    // Both pipe and XPC replies use one line of JSON; legacy plain-text replies
    // are still readable. Do not infer failure categories from translated text.
    public var wireMessage: String {
        guard let data = try? JSONEncoder().encode(self) else { return message }
        return String(decoding: data, as: UTF8.self)
    }

    public static func fromWire(_ message: String) -> Self {
        (try? JSONDecoder().decode(Self.self, from: Data(message.utf8))) ?? Self(message)
    }

    public static func wrapping(_ error: Error) -> Self {
        error as? Self ?? Self(error.localizedDescription)
    }
}

public enum SleepGuardPowerState {
    public static func isDisabled(in output: String) -> Bool {
        reportedDisabledState(in: output) == true
    }

    static func reportedDisabledState(in output: String) -> Bool? {
        var explicitState: Bool?
        var inCurrentSettings = false
        var hasSleepSetting = false
        for line in output.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: \.isWhitespace)
            if fields.first == "SleepDisabled" {
                guard fields.count == 2, fields[1] == "0" || fields[1] == "1" else { return nil }
                let value = fields[1] == "1"
                if let explicitState, explicitState != value { return nil }
                explicitState = value
            } else if fields == ["Currently", "in", "use:"] {
                inCurrentSettings = true
            } else if inCurrentSettings, fields.count >= 2, fields[0] == "sleep", UInt(fields[1]) != nil {
                hasSleepSetting = true
            }
        }
        // A normal pmset report can omit the global override when it is unset.
        return explicitState ?? (hasSleepSetting ? false : nil)
    }
}
