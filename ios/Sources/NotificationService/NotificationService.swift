import DiskhoundSync
import Foundation
import UserNotifications

final class NotificationService: UNNotificationServiceExtension {
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var bestAttemptContent: UNMutableNotificationContent?

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        self.contentHandler = contentHandler
        let mutableContent = (request.content.mutableCopy() as? UNMutableNotificationContent)
            ?? UNMutableNotificationContent()
        self.bestAttemptContent = mutableContent

        let store = KeychainIOSVaultStore()
        let cache = SharedVaultCache()

        guard let credentials = try? store.load() else {
            applyFallback(to: mutableContent)
            contentHandler(mutableContent)
            return
        }

        let cachedRecipesByDevice: [String: [RemoteCleanupMetadata]] = Dictionary(
            (cache.load()?.hosts ?? []).compactMap { host in
                host.bundle.map { (host.deviceId, $0.cleanups) }
            },
            uniquingKeysWith: { first, _ in first }
        )

        do {
            let decrypted = try NotificationPayloadDecryptor.decrypt(
                userInfo: request.content.userInfo,
                credentials: credentials,
                knownRecipesByDevice: cachedRecipesByDevice
            )

            mutableContent.title = decrypted.payload.title
            mutableContent.body = decrypted.payload.body
            mutableContent.interruptionLevel = decrypted.interruptionLevel

            var updatedUserInfo = mutableContent.userInfo
            updatedUserInfo[DiskhoundNotificationConstants.userInfoDeviceIdKey] = decrypted.payload.deviceId
            mutableContent.userInfo = updatedUserInfo

            let actions = QuickActionFilter.makeNotificationActions(from: decrypted.quickActions)
            if !actions.isEmpty {
                let category = UNNotificationCategory(
                    identifier: DiskhoundNotificationConstants.alertCategoryIdentifier,
                    actions: actions,
                    intentIdentifiers: [],
                    options: []
                )
                UNUserNotificationCenter.current().setNotificationCategories([category])
                mutableContent.categoryIdentifier = DiskhoundNotificationConstants.alertCategoryIdentifier
            }
        } catch {
            applyFallback(to: mutableContent)
        }

        contentHandler(mutableContent)
    }

    override func serviceExtensionTimeWillExpire() {
        if let contentHandler, let bestAttemptContent {
            applyFallback(to: bestAttemptContent)
            contentHandler(bestAttemptContent)
        }
    }

    private func applyFallback(to content: UNMutableNotificationContent) {
        if content.title.isEmpty {
            content.title = "Diskhound Alert"
        }
        if content.body.isEmpty {
            content.body = "Open Diskhound to view alert details."
        }
    }
}
