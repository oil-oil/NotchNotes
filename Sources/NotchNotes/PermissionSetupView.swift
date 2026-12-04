import AppKit
import SwiftUI

struct PermissionSetupSelection: Equatable {
    var helper = false
    var login = false

    func available(in status: PermissionSetupStatus, canConfigureLogin: Bool) -> Self {
        Self(helper: helper && status.helper?.isReady == false,
             login: login && canConfigureLogin && status.login != .enabled)
    }
}

struct PermissionSetupView: View {
    @ObservedObject var store: AppSettingsStore
    let close: () -> Void

    @State private var status = PermissionSetupStatus()
    @State private var selection = PermissionSetupSelection(helper: true)
    @State private var submitted: PermissionSetupSelection?
    @State private var applying = false
    @State private var errors = PermissionSetupErrors()

    private var strings: AppStrings { store.strings }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let submitted {
                Text(strings.setupResults).font(.headline)
                if submitted.helper {
                    resultRow(strings.backgroundHelper, enabled: status.helper?.isReady == true,
                              pending: status.helper?.needsApproval == true, error: errors.helper)
                }
                if submitted.login {
                    resultRow(strings.launchAtLogin, enabled: status.login == .enabled,
                              pending: status.login == .requiresApproval, error: errors.login)
                }
                resultActions(submitted)
            } else {
                Text(strings.permissionSetupIntro).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 4) {
                    if status.helper?.isReady == true {
                        enabledRow(strings.backgroundHelper)
                    } else {
                        Toggle(strings.backgroundHelper, isOn: $selection.helper)
                            .disabled(status.helper == nil)
                        Text(status.helper == nil ? strings.setupInApplications : strings.backgroundHelperHelp)
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                if status.login == .enabled {
                    enabledRow(strings.launchAtLogin)
                } else {
                    Toggle(strings.launchAtLogin, isOn: $selection.login)
                        .disabled(!store.canConfigureLaunchAtLogin)
                }
                HStack {
                    Spacer()
                    Button(strings.setupLater, action: close)
                    Button(strings.setupApply) {
                        refresh()
                        let requested = selection.available(in: status, canConfigureLogin: store.canConfigureLaunchAtLogin)
                        guard requested.helper || requested.login else { return }
                        submitted = requested
                        apply(requested)
                    }
                    .disabled(!selection.helper && !selection.login)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22)
        .frame(width: 450)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func enabledRow(_ title: String) -> some View {
        HStack {
            Text(title)
            Text(strings.setupReady).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func resultRow(_ title: String, enabled: Bool, pending: Bool, error: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            if enabled { Text(strings.setupReady).foregroundStyle(.secondary) }
            else if pending { Text(strings.setupPending).foregroundStyle(.secondary) }
            else if applying { ProgressView().controlSize(.small) }
            else { Text(error ?? strings.setupUnconfirmed).foregroundStyle(.red) }
        }
    }

    private func resultActions(_ request: PermissionSetupSelection) -> some View {
        let complete = status.allEnabled(helper: request.helper, login: request.login)
        let pending = status.needsApproval(helper: request.helper, login: request.login)
        let retryHelper = request.helper && status.helper?.isReady != true && status.helper?.needsApproval != true
        let retryLogin = request.login && status.login != .enabled && status.login != .requiresApproval
        return HStack {
            if pending {
                Button(strings.openSystemSettings) { openSettingsIfNeeded(request) }
            }
            Spacer()
            Button(complete ? strings.setupDone : strings.setupLater) {
                refresh()
                if !complete || status.allEnabled(helper: request.helper, login: request.login) { close() }
            }
            if retryHelper || retryLogin {
                Button(strings.setupRetry) { apply(request) }
            }
        }
        .disabled(applying)
    }

    private func refresh() {
        status = store.permissionSetupStatus
        if submitted == nil {
            selection = selection.available(in: status, canConfigureLogin: store.canConfigureLaunchAtLogin)
        }
    }

    private func apply(_ request: PermissionSetupSelection) {
        applying = true
        Task { @MainActor in
            errors = await store.applyPermissionSetup(helper: request.helper, login: request.login)
            applying = false
            openSettingsIfNeeded(request)
        }
    }

    private func openSettingsIfNeeded(_ request: PermissionSetupSelection) {
        refresh()
        if status.needsApproval(helper: request.helper, login: request.login) {
            SystemSleepGuard.openApprovalSettings()
        }
    }
}
