import AppKit
import SwiftUI

struct AddressPanel: View {
    @ObservedObject var monitor: AddressMonitor
    @ObservedObject var feedback: CopyFeedback
    @ObservedObject var login: LoginSettings

    private var status: String {
        let checked = monitor.result.map { Self.clock.string(from: $0.checkedAt) }
        switch monitor.state {
        case .current:
            return checked.map { "更新于 \($0)" } ?? "正在查询…"
        case .failed:
            return checked.map { "更新失败 · 上次 \($0)" } ?? "更新失败，请重试"
        case .offline:
            return checked.map { "网络离线 · 上次 \($0)" } ?? "网络离线"
        case .waiting, .checking:
            return checked.map { "等待更新 · 上次 \($0)" } ?? "正在查询…"
        }
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("公网 IPv4")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.primary.opacity(0.76))
                Spacer()
                Button {
                    monitor.toggleAddressVisibility()
                } label: {
                    Image(systemName: monitor.isAddressHidden ? "eye.slash" : "eye")
                        .frame(width: 22, height: 15)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.primary.opacity(0.76))
                .accessibilityLabel(monitor.isAddressHidden ? "显示 IP" : "隐藏 IP")
                .help(monitor.isAddressHidden ? "显示 IP" : "隐藏 IP")
            }

            HStack(spacing: 8) {
                Text(monitor.isAddressHidden ? "IP 已隐藏" : (monitor.result?.address ?? "—"))
                    .font(.system(size: 18, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .accessibilityLabel(monitor.isAddressHidden
                        ? "公网 IPv4 已隐藏"
                        : "公网 IPv4，\(monitor.result?.address ?? "暂无地址")")
                Spacer(minLength: 0)
                Button(!monitor.isAddressHidden && feedback.address != nil && feedback.address == monitor.result?.address ? "已复制" : "复制") {
                    if !monitor.isAddressHidden, let address = monitor.result?.address { feedback.copy(address) }
                }
                .controlSize(.small)
                .frame(width: 48, alignment: .trailing)
                .disabled(monitor.result == nil || monitor.isAddressHidden)
            }
            .padding(.top, 5)

            if monitor.isLocationEnabled, let result = monitor.result {
                Label(
                    result.location?.detail ?? (monitor.isLocating ? "正在查询归属地…" : "归属地暂不可用"),
                    systemImage: "mappin"
                )
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .help(result.location?.detail ?? "公网 IP 归属地")
                .padding(.top, 7)
            }

            if !monitor.isLocationEnabled {
                VStack(alignment: .leading, spacing: 4) {
                    Text("启用后会将公网 IPv4 发送给 GeoJS 查询归属地。")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.primary.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                    Button("启用归属地") { monitor.setLocationEnabled(true) }
                        .controlSize(.small)
                }
                .padding(.top, 7)
            }

            Text(status)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Color.primary.opacity(0.76))
                .padding(.top, 5)
                .accessibilityLabel(monitor.isStale ? "地址已过期，\(status)" : status)

            if let change = monitor.lastChange {
                changeSummary(change)
                    .padding(.top, 9)
            }

            if login.needsApproval || login.changeFailed {
                Button(login.needsApproval ? "在系统设置中允许登录启动" : "登录启动设置未成功 · 打开系统设置") {
                    login.openSystemSettings()
                }
                .buttonStyle(.link)
                .font(.system(size: 11))
                .padding(.top, 7)
            }

            Divider().padding(.vertical, 10)

            HStack {
                Button {
                    monitor.refresh()
                } label: {
                    Label(monitor.isRefreshing ? "刷新中…" : "刷新", systemImage: "arrow.clockwise")
                }
                .disabled(monitor.isRefreshing)
                .controlSize(.small)

                Spacer()

                Menu {
                    Section("自动刷新") {
                        Picker("刷新间隔", selection: Binding(
                            get: { monitor.interval },
                            set: { monitor.selectInterval($0) }
                        )) {
                            ForEach(AddressMonitor.Interval.allCases, id: \.self) { interval in
                                Text(interval.title).tag(interval)
                            }
                        }
                        .pickerStyle(.inline)
                    }
                    Divider()
                    if monitor.isLocationEnabled {
                        Button("关闭归属地") { monitor.setLocationEnabled(false) }
                    }
                    Toggle("登录时启动", isOn: Binding(
                        get: { login.isRegistered },
                        set: { login.setEnabled($0) }
                    ))
                    Divider()
                    Button("退出 Public IP Check") { NSApp.terminate(nil) }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .controlSize(.small)
                .accessibilityLabel("更多选项")
                .help("刷新间隔和退出")
            }
        }
        .padding(14)
        .frame(width: 240)
    }

    private func changeSummary(_ change: AddressMonitor.Change) -> some View {
        let previous = change.previous.location?.countryCode ?? "—"
        let current = change.current.location?.countryCode ?? "—"
        let time = Self.clock.string(from: change.detectedAt)
        let route = monitor.isLocationEnabled ? " · \(previous) → \(current)" : ""

        return VStack(alignment: .leading, spacing: 3) {
            Text("最近变化  \(time)\(route)")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(Color.primary.opacity(0.76))
                .lineLimit(1)

            if !monitor.isAddressHidden {
                Text("\(change.previous.address) → \(change.current.address)")
                    .font(.system(size: 10).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
    }
}

@MainActor
final class CopyFeedback: ObservableObject {
    @Published private(set) var address: String?
    private var clearCopied: Task<Void, Never>?

    func copy(_ address: String) {
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(address, forType: .string) else { return }
        clearCopied?.cancel()
        self.address = address
        clearCopied = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.address = nil
        }
    }
}
