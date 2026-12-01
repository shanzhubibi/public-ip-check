import AppKit
import Combine
import Network
import SwiftUI
import SystemConfiguration

private let proxySettingsNotification = Notification.Name("PublicIPCheck.proxySettingsChanged")

@MainActor
final class MenuBarController: NSObject, NSApplicationDelegate {
    private let monitor: AddressMonitor
    private let pathMonitor = NWPathMonitor()
    private let login = LoginSettings()
    private lazy var panel = StatusPanel(
        content: AddressPanel(monitor: monitor, feedback: CopyFeedback(), login: login)
    )
    private var item: NSStatusItem?
    private var proxyStore: SCDynamicStore?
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
            .combineLatest(monitor.$isRefreshSlow, monitor.$showsRecentChange)
            .sink { [weak self] snapshot, slow, changed in
                let (result, state, hidden) = snapshot
                self?.updateTitle(result: result, state: state, hidden: hidden, slow: slow, changed: changed)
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
        observeProxySettings()

        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(willSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        notifications.addObserver(self, selector: #selector(didWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(displayChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        monitor.start()
    }

    private func observeProxySettings() {
        guard let store = SCDynamicStoreCreate(nil, "Public IP Check" as CFString, { _, _, _ in
            NotificationCenter.default.post(name: proxySettingsNotification, object: nil)
        }, nil) else { return }
        let keys = [SCDynamicStoreKeyCreateProxies(nil)] as CFArray
        guard SCDynamicStoreSetNotificationKeys(store, keys, nil),
              SCDynamicStoreSetDispatchQueue(store, .main) else { return }
        proxyStore = store
        NotificationCenter.default.addObserver(
            self, selector: #selector(proxySettingsChanged(_:)), name: proxySettingsNotification, object: nil
        )
    }

    @objc private func proxySettingsChanged(_ notification: Notification) {
        monitor.proxySettingsChanged()
    }

    private func updateTitle(
        result: AddressMonitor.Result?, state: AddressMonitor.State, hidden: Bool,
        slow: Bool, changed: Bool
    ) {
        guard let button = item?.button else { return }
        let address = result?.address ?? "—"
        let titleWithLocation: String
        if hidden {
            titleWithLocation = result?.location?.countryCode ?? "IP"
        } else {
            titleWithLocation = result?.location.map { "\($0.countryCode)  \(address)" } ?? address
        }
        let notice: (symbol: String, description: String)? = switch (state, slow, changed) {
        case (.offline, _, _): ("!", "网络已断开")
        case (_, true, _): ("…", "公网 IPv4 查询较慢")
        case (.failed, _, _): ("!", "公网 IPv4 查询失败")
        case (.waiting, _, _) where result != nil: ("↻", "正在重新检测公网 IPv4")
        case (.current, _, true): ("↔", "公网 IPv4 已变化")
        default: nil
        }
        let showsOldResult = result != nil && [.waiting, .failed, .offline].contains(state)
        let status = notice.map { $0.description + (showsOldResult ? "，显示上一次结果" : "") }
        let title = notice.map { "\(titleWithLocation) \($0.symbol)" } ?? titleWithLocation
        button.attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)]
        )
        let description = hidden ? "公网 IPv4 已隐藏" : "公网 IPv4，\(result?.address ?? "暂无地址")"
        let detail = result?.location.map { "\(description)，归属地 \($0.detail)" } ?? description
        button.setAccessibilityLabel(status.map { "\(detail)，\($0)" } ?? detail)
        let tooltip = result?.location?.detail ?? "公网 IPv4"
        button.toolTip = status.map { "\(tooltip)\n\($0)" } ?? tooltip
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
