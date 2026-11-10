import AppKit
import Foundation
import TDLibKit
import UserNotifications

/// 系統通知與 Dock 未讀數。
/// 要不要通知由 TDLib 判斷（updateNotificationGroup 已套用靜音、@提及等設定），這裡只負責顯示。
@MainActor
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    private var center: UNUserNotificationCenter { .current() }

    func requestAuthorization() {
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func handle(_ u: UpdateNotificationGroup, service: TelegramService) {
        if !u.removedNotificationIds.isEmpty {
            center.removeDeliveredNotifications(withIdentifiers: u.removedNotificationIds.map(Self.identifier))
        }
        for n in u.addedNotifications {
            guard case .notificationTypeNewMessage(let nm) = n.type else { continue }
            let m = nm.message
            // 正在看這個聊天就不跳通知
            if NSApp.isActive, service.activeChatId == u.chatId { continue }

            let content = UNMutableNotificationContent()
            let hide = service.shouldHideNotificationContent()
            if hide {
                // App 鎖鎖定中：不透露是誰、說了什麼
                content.title = "MyTG"
                content.body = L("你有一則新訊息")
            } else {
                let chatTitle = service.isSavedMessages(u.chatId)
                    ? L("儲存的訊息") : (service.chats[u.chatId]?.title ?? "MyTG")
                content.title = chatTitle
                // 群組：副標題放發送者
                if u.chatId < 0 {
                    let sender = service.senderAvatar(of: m).title
                    if sender != chatTitle { content.subtitle = sender }
                }
                content.body = nm.showPreview ? m.content.previewText : L("新訊息")
            }
            content.sound = n.isSilent ? nil : .default
            content.threadIdentifier = "\(u.chatId)"
            content.userInfo = ["chatId": u.chatId]
            center.add(UNNotificationRequest(identifier: Self.identifier(n.id), content: content, trigger: nil))
        }
    }

    func updateDockBadge(_ count: Int) {
        NSApp.dockTile.badgeLabel = count > 0 ? (count > 99 ? "99+" : "\(count)") : nil
    }

    private static func identifier(_ id: Int) -> String { "tdlib-notification-\(id)" }

    // MARK: - UNUserNotificationCenterDelegate

    /// App 在前景也顯示橫幅（正在看的聊天已在 handle 過濾掉）
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    /// 點通知 → 帶到前景並打開那個聊天
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let chatId = response.notification.request.content.userInfo["chatId"] as? Int64
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            if let chatId {
                NotificationCenter.default.post(name: .openChat, object: nil, userInfo: ["chatId": chatId])
            }
            completionHandler()
        }
    }
}
