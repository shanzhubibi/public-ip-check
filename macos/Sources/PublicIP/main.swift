import AppKit
import Combine
import Network
import SwiftUI

@MainActor
final class MenuBarController: NSObject, NSApplicationDelegate {
    private let monitor: AddressMonitor
    private let pathMonitor = NWPathMonitor()
    private let login = LoginSettings()
    private lazy var panel = StatusPanel(
        content: AddressPanel(monitor: monitor, feedback: CopyFeedback(), login: login)
    )
    private var item: NSStatusItem?
    private var subscriptions = Set<AnyCancellable>()

    init(monitor: AddressMonitor = AddressMonitor()) {
        self.monitor = monitor
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        item.button?.target = self
        item.button?.action = #selector(togglePanel(_:))

        monitor.$result.combineLatest(monitor.$state, monitor.$isAddressHidden)
            .sink { [weak self] result, state, hidden in
                self?.updateTitle(result: result, state: state, hidden: hidden)
            }.store(in: &subscriptions)

        monitor.$isLocationEnabled.sink { [weak self] _ in
            self?.repositionOpenPanel()
        }.store(in: &subscriptions)

        login.objectWillChange.sink { [weak self] _ in
            self?.repositionOpenPanel()
        }.store(in: &subscriptions)

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            DispatchQueue.main.async { [weak self] in
                self?.monitor.networkChanged(available: available)
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "local.public-ip.network-path"))

        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(willSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        notifications.addObserver(self, selector: #selector(didWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(displayChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        monitor.start()
    }

    private func updateTitle(result: AddressMonitor.Result?, state: AddressMonitor.State, hidden: Bool) {
        guard let button = item?.button else { return }
        let address = result?.address ?? "—"
        let stale = result != nil && [.waiting, .failed, .offline].contains(state)
        let titleWithLocation: String
        if hidden {
            titleWithLocation = result?.location?.countryCode ?? "IP"
        } else {
            titleWithLocation = result?.location.map { "\($0.countryCode)  \(address)" } ?? address
        }
        let title = stale ? "\(titleWithLocation) ·" : titleWithLocation
        button.attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)]
        )
        let description = hidden ? "公网 IPv4 已隐藏" : "公网 IPv4，\(result?.address ?? "暂无地址")"
        let detail = result?.location.map { "\(description)，归属地 \($0.detail)" } ?? description
        button.setAccessibilityLabel(stale ? "\(detail)，地址已过期" : detail)
        let tooltip = result?.location?.detail ?? "公网 IPv4"
        button.toolTip = stale ? "\(tooltip) · 地址已过期" : tooltip
        repositionOpenPanel()
    }

    private func repositionOpenPanel() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.panel.reposition()
        }
    }

    @objc private func togglePanel(_ sender: NSStatusBarButton) {
        if panel.isVisible {
            panel.dismiss()
        } else {
            login.refreshStatus()
            panel.show(below: sender)
        }
    }

    @objc private func displayChanged(_ notification: Notification) {
        if panel.isVisible { panel.reposition() }
    }

    @objc private func willSleep(_ notification: Notification) {
        panel.dismiss()
        monitor.prepareForSleep()
    }
    @objc private func didWake(_ notification: Notification) { monitor.wake() }
}

let application = NSApplication.shared
let controller = MenuBarController()
application.setActivationPolicy(.accessory)
application.delegate = controller
application.run()
