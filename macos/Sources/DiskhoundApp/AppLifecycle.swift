import AppKit
import Darwin
import DiskhoundCore
import UserNotifications

@MainActor
enum AppLifecycle {
    static func claimInstance() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(id + ".lock")
        // Keep this descriptor until exit. Child processes must not inherit the lock.
        let fd = open(file.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { return }
        let busy = errno == EWOULDBLOCK
        close(fd)
        guard busy else { return }
        NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .first { $0.processIdentifier != getpid() }?.activate()
        exit(0)
    }
}

extension AppState {
    var displayUnit: Double { capacityUnitMode == .binary ? 1_073_741_824 : 1_000_000_000 }
    var unit: String { capacityUnitMode == .binary ? "GiB" : "GB" }

    func formatHuman(_ bytes: Int64) -> String { format(bytes, compact: false) }
    func formatCompact(_ bytes: Int64) -> String { format(bytes, compact: true) }
    func formatSignedDelta(_ bytes: Int64) -> String {
        (bytes > 0 ? "+" : "") + formatHuman(bytes)
    }

    private func format(_ bytes: Int64, compact: Bool) -> String {
        let binary = capacityUnitMode == .binary
        let base = binary ? 1024.0 : 1000.0
        var value = Double(bytes)
        var prefix = ""
        for next in ["K", "M", "G", "T", "P", "E"] where abs(value) >= base {
            value /= base
            prefix = next
        }
        if prefix.isEmpty { return "\(bytes) B" }
        let suffix = prefix + (binary ? "i" : "")
        let number = String(format: abs(value) >= 100 ? "%.0f" : "%.1f", value)
        return number + (compact ? suffix : " " + suffix + "B")
    }

    func relaunchApp() {
        guard !isRelaunching, running == nil else { return }
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app" else {
            lastError = l10n.t("Run Diskhound.app to restart automatically.", "自动重启仅在运行 Diskhound.app 时可用。")
            return
        }
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", """
            while kill -0 "$1" 2>/dev/null; do /bin/sleep 0.1; done
            exec /usr/bin/open "$2"
            """, "_", String(getpid()), bundle.path]
        helper.standardInput = FileHandle.nullDevice
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        // Only launch the helper once AppKit has accepted termination.
        let center = NotificationCenter.default
        let observer = center.addObserver(forName: NSApplication.willTerminateNotification,
                                          object: NSApp, queue: nil) { _ in
            do {
                try helper.run()
            } catch {
                NSLog("Diskhound relaunch failed: %@", error.localizedDescription)
            }
        }
        isRelaunching = true
        NSApp.terminate(nil)
        // A cancelled quit must not relaunch the app on a later, unrelated exit.
        center.removeObserver(observer)
        isRelaunching = false
    }

    func refreshNotificationStatus() async {
        guard Bundle.main.bundleIdentifier != nil else {
            notificationAuthStatus = .notDetermined
            return
        }
        notificationAuthStatus = await Self.currentNotificationAuthorizationStatus()
    }

    private nonisolated static func currentNotificationAuthorizationStatus() async -> UNAuthorizationStatus {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                continuation.resume(returning: settings.authorizationStatus)
            }
        }
    }

    func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
            NSWorkspace.shared.open(url)
        }
    }

    func sendTestAlert() async {
        testAlertStatus = l10n.t("Sending...", "发送中...")
        await flushPendingWrites()
        if config.localNotificationsEnabled && Bundle.main.bundleIdentifier != nil {
            await refreshNotificationStatus()
            if notificationAuthStatus == .notDetermined {
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                await refreshNotificationStatus()
            }
            if notificationAuthStatus == .denied {
                let hasOtherChannels = !config.alertCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !config.alertWebhookURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if !hasOtherChannels {
                    testAlertStatus = l10n.t(
                        "Notifications are disabled in System Settings.",
                        "系统设置中未开启通知权限。"
                    )
                    return
                }
            }
        }
        do {
            let resp = try await cli.runJSON(["test-alert", "--json"], as: TestAlertResponse.self)
            var delivered = resp.delivered
            if config.localNotificationsEnabled {
                Self.makeLocalNotifier()?(resp.payload.title, resp.payload.body)
                delivered = true
            }
            if delivered && resp.errors.isEmpty {
                testAlertStatus = l10n.t("Delivered successfully", "发送成功")
            } else if resp.errors.isEmpty {
                testAlertStatus = l10n.t(
                    "No alert channel enabled (configure Command Hook, Webhook, or Local Notifications)",
                    "未启用任何告警渠道（请配置命令钩子、Webhook 或本地通知）"
                )
            } else {
                testAlertStatus = l10n.t("Failed: ", "发送失败：") + resp.errors.joined(separator: "; ")
            }
            await reloadHistory()
        } catch {
            testAlertStatus = l10n.t("Error: ", "错误：") + error.localizedDescription
        }
    }

    func requestNotificationPermissionIfBundled() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func makeLocalNotifier() -> (@Sendable (String, String) -> Void)? {
        if Bundle.main.bundleIdentifier != nil {
            return { title, body in
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = body
                content.sound = .default
                let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
                UNUserNotificationCenter.current().add(req)
            }
        }
        return { title, body in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            let escapedTitle = title.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let escapedBody = body.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            process.arguments = ["-e", "display notification \"\(escapedBody)\" with title \"\(escapedTitle)\""]
            try? process.run()
        }
    }
}
