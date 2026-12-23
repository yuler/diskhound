import AppKit
import Darwin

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
}
