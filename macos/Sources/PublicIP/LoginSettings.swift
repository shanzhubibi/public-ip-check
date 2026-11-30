import Combine
import ServiceManagement

@MainActor
final class LoginSettings: ObservableObject {
    @Published private(set) var status: SMAppService.Status
    @Published private(set) var changeFailed = false
    private let service = SMAppService.mainApp

    init() {
        status = service.status
    }

    var isRegistered: Bool { status == .enabled || status == .requiresApproval }
    var needsApproval: Bool { status == .requiresApproval }

    func refreshStatus() {
        let current = service.status
        if status != current { status = current }
    }

    func setEnabled(_ enabled: Bool) {
        refreshStatus()
        guard enabled != isRegistered else { return }

        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
            changeFailed = false
        } catch {
            changeFailed = true
        }
        refreshStatus()
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
