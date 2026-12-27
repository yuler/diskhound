import DiskhoundSync
import SwiftUI
import UIKit
import UserNotifications

// MARK: - App Delegate (APNs + Notification Quick Actions)

@MainActor
final class DiskhoundAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    weak var appModel: VaultAppModel?
    private var pendingAPNsToken: String?

    func attach(appModel: VaultAppModel) {
        self.appModel = appModel
        if let token = pendingAPNsToken {
            pendingAPNsToken = nil
            Task {
                await appModel.registerAPNsToken(token)
            }
        }
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        Task {
            let granted = (try? await center.requestAuthorization(options: [.alert, .badge, .sound])) ?? false
            if granted {
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
        return true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        let hexToken = deviceToken.map { String(format: "%02x", $0) }.joined()
        if let appModel {
            Task {
                await appModel.registerAPNsToken(hexToken)
            }
        } else {
            pendingAPNsToken = hexToken
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let actionId = response.actionIdentifier
        guard let recipeId = QuickActionFilter.recipeId(fromActionIdentifier: actionId) else {
            return
        }
        let hostId = response.notification.request.content.userInfo[
            DiskhoundNotificationConstants.userInfoDeviceIdKey
        ] as? String

        await handleQuickAction(recipeId: recipeId, hostId: hostId)
    }

    private func handleQuickAction(recipeId: String, hostId: String?) async {
        await appModel?.handleNotificationQuickAction(recipeId: recipeId, hostId: hostId)
    }
}

// MARK: - App Entry Point

@main
struct DiskhoundIOSApp: App {
    @UIApplicationDelegateAdaptor(DiskhoundAppDelegate.self) private var appDelegate
    @State private var model = VaultAppModel()
    @State private var selectedTab = 0

    var body: some Scene {
        WindowGroup {
            TabView(selection: $selectedTab) {
                DevicesOverviewView(model: model, openPairingTab: { selectedTab = 1 })
                    .tabItem {
                        Label("Devices", systemImage: "internaldrive")
                    }
                    .tag(0)

                PairingAndSettingsView(model: model)
                    .tabItem {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .tag(1)
            }
            .task {
                appDelegate.attach(appModel: model)
                await model.loadInitialState()
            }
            .onOpenURL { url in
                guard url.scheme?.lowercased() == PairingPayload.scheme else { return }
                selectedTab = 1
                Task {
                    await model.joinVault(uriString: url.absoluteString)
                }
            }
            .sheet(item: $model.pendingConfirmation) { pending in
                CleanupConfirmSheet(
                    pending: pending,
                    onConfirm: {
                        model.pendingConfirmation = nil
                        Task {
                            await model.executeCleanup(hostId: pending.hostId, recipe: pending.recipe)
                        }
                    },
                    onCancel: {
                        model.pendingConfirmation = nil
                    }
                )
            }
        }
    }
}
