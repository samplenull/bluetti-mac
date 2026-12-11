import Foundation
import UserNotifications

/// Local notifications do not depend on Telegram, credentials or network.
@MainActor
final class NativeNotifications: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
    }

    func requestPermission() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound])
    }

    func send(title: String, body: String, critical: Bool = false) async throws {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        // A distinct bundled sound, still subject to system notification settings.
        if critical, Bundle.main.url(forResource: "CriticalBattery", withExtension: "wav") != nil {
            content.sound = UNNotificationSound(named: UNNotificationSoundName(rawValue: "CriticalBattery.wav"))
        } else {
            content.sound = .default
        }
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        try await center.add(request)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
