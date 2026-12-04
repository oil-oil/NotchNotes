import Foundation

public protocol SleepPowerControlling {
    func isSleepDisabled() throws -> Bool
    func setSleepDisabled(_ disabled: Bool) throws
}

public protocol SleepOwnershipStoring {
    func isOwned() throws -> Bool
    func setOwned(_ owned: Bool) throws
}

// All access is serialized by the daemon. The journal is durable before enabling
// sleep prevention, so launchd can recover even after SIGKILL or a power loss.
public final class SleepLeaseController {
    private let power: any SleepPowerControlling
    private let ownership: any SleepOwnershipStoring
    private let now: () -> TimeInterval
    private let leaseDuration: TimeInterval
    private var owner: UUID?
    private var deadline: TimeInterval = 0
    private var powerRepairs: [TimeInterval] = []

    public init(
        power: any SleepPowerControlling,
        ownership: any SleepOwnershipStoring,
        leaseDuration: TimeInterval = SleepGuardService.leaseDuration,
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.power = power
        self.ownership = ownership
        self.leaseDuration = leaseDuration
        self.now = now
    }

    public func recoverAfterRestart() throws {
        owner = nil
        try restoreIfOwned()
    }

    public func begin(session: UUID) throws {
        try tick()
        guard owner == nil || owner == session else {
            throw SleepGuardFailure("Another NotchNotes window is already keeping this Mac awake.")
        }
        if owner == session {
            try renew(session: session)
            return
        }
        guard try !power.isSleepDisabled() else {
            throw SleepGuardFailure("Sleep is already disabled by another process.", code: .alreadyDisabled)
        }
        try ownership.setOwned(true)
        do {
            try power.setSleepDisabled(true)
            guard try power.isSleepDisabled() else {
                throw SleepGuardFailure("macOS didn’t enable closed-lid keep-awake mode.")
            }
            owner = session
            powerRepairs.removeAll()
            deadline = now() + leaseDuration
        } catch {
            try? restoreIfOwned()
            throw error
        }
    }

    public func renew(session: UUID) throws {
        try requireLiveLease(session)
        let renewalStarted = now()
        let isDisabled = try power.isSleepDisabled()
        // The power query may outlast the lease.
        try requireLiveLease(session)
        if !isDisabled {
            // UU and other power utilities can clear the shared flag on a power
            // source change. Only a live, authenticated owner may restore its
            // explicit keep-awake intent; expired or foreign leases cannot.
            let time = now()
            powerRepairs.removeAll { time - $0 >= 30 }
            guard powerRepairs.count < 3 else {
                try end(session: session)
                throw SleepGuardFailure("Another app is repeatedly changing the sleep setting. Keep-awake has stopped; check the other app’s power settings before trying again.", code: .powerConflict)
            }
            powerRepairs.append(time)
            do {
                try power.setSleepDisabled(true)
                guard try power.isSleepDisabled() else {
                    throw SleepGuardFailure("The sleep setting could not be restored after a power change.", code: .powerConflict)
                }
                try requireLiveLease(session)
            } catch {
                // Prevent a subsequent heartbeat from reviving a failed repair.
                owner = nil
                try? restoreIfOwned()
                throw error
            }
        }
        // Slow I/O must not grant extra lifetime or revive an expired lease.
        deadline = renewalStarted + leaseDuration
    }

    private func requireLiveLease(_ session: UUID) throws {
        try tick()
        guard owner == session else {
            throw SleepGuardFailure("The keep-awake session expired. Click the coffee cup to start again.", code: .sessionExpired)
        }
    }

    public func end(session: UUID) throws {
        guard owner == session else { return }
        owner = nil
        try restoreIfOwned()
    }

    public func recoverLegacySleep() throws {
        try tick()
        guard owner == nil else {
            throw SleepGuardFailure("A keep-awake session is still active.")
        }
        // Only an authenticated app may request recovery of pre-helper versions.
        if try power.isSleepDisabled() { try ownership.setOwned(true) }
        try restoreIfOwned()
    }

    public func tick() throws {
        if owner != nil, now() >= deadline { owner = nil }
        if owner == nil { try restoreIfOwned() }
    }

    public func shutdown() throws {
        owner = nil
        try restoreIfOwned()
    }

    private func restoreIfOwned() throws {
        guard try ownership.isOwned() else { return }
        try power.setSleepDisabled(false)
        guard try !power.isSleepDisabled() else {
            throw SleepGuardFailure("macOS hasn’t restored normal sleep yet. The helper will retry.")
        }
        // Keep the recovery marker until the OS confirms sleep is restored.
        try ownership.setOwned(false)
    }
}
