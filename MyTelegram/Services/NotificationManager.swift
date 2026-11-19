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
            // 正在看這個聊天就不跳通知（必須是目前顯示的帳號）
            let accounts = AccountManager.shared
            if NSApp.isActive, accounts.activeId == service.accountId, service.activeChatId == u.chatId { continue }

            let content = UNMutableNotificationContent()
            let hide = service.shouldHideNotificationContent()
            if service.isSecret(u.chatId) {
                // D4：秘密聊天一律不透露內容
                content.title = "Foldlock"
                content.body = L("你有一則新的秘密訊息")
            } else if hide {
                // App 鎖鎖定中：不透露是誰、說了什麼
                content.title = "Foldlock"
                content.body = L("你有一則新訊息")
            } else {
                let chatTitle = service.isSavedMessages(u.chatId)
                    ? L("儲存的訊息") : (service.chats[u.chatId]?.title ?? "Foldlock")
                content.title = chatTitle
                // 群組：副標題放發送者
                if u.chatId < 0 {
                    let sender = service.senderAvatar(of: m).title
                    if sender != chatTitle { content.subtitle = sender }
                }
                content.body = nm.showPreview ? m.content.previewText : L("新訊息")
                // D3：多帳號時註明是哪個帳號收到的
                if accounts.hasMultiple {
                    let acct = "→ " + accounts.displayName(service.accountId)
                    content.subtitle = content.subtitle.isEmpty ? acct : content.subtitle + "  " + acct
                }
                // 聊天頭像顯示在通知右側（跟官方一樣）；還沒下載就先請 TDLib 下載，下一則就有
                if !service.isSavedMessages(u.chatId), let a = Self.avatarAttachment(service: service, chatId: u.chatId) {
                    content.attachments = [a]
                }
            }
            content.sound = n.isSilent ? nil : .default
            content.threadIdentifier = "\(u.chatId)"
            content.userInfo = ["chatId": u.chatId, "account": service.accountId]
            center.add(UNNotificationRequest(identifier: Self.identifier(n.id), content: content, trigger: nil))
        }
    }

    func updateDockBadge(_ count: Int) {
        NSApp.dockTile.badgeLabel = count > 0 ? (count > 99 ? "99+" : "\(count)") : nil
    }

    private static func identifier(_ id: Int) -> String { "tdlib-notification-\(id)" }

    /// 系統會把附件檔「搬走」，所以先複製一份到暫存資料夾再交出去
    private static func avatarAttachment(service: TelegramService, chatId: Int64) -> UNNotificationAttachment? {
        let file = service.chats[chatId]?.photo?.small
        guard let path = service.localPath(for: file) else {
            service.download(file)
            return nil
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MyTG-notif", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let copy = dir.appendingPathComponent(UUID().uuidString + ".jpg")
        guard (try? FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: copy)) != nil else { return nil }
        return try? UNNotificationAttachment(identifier: "avatar", url: copy, options: nil)
    }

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
        let info = response.notification.request.content.userInfo
        let chatId = info["chatId"] as? Int64
        let account = info["account"] as? String
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            if let chatId {
                // 切到收到通知的帳號，主畫面出現後打開聊天
                MainActor.assumeIsolated {
                    AccountManager.shared.openFromNotification(account: account, chatId: chatId)
                }
            }
            completionHandler()
        }
    }
}
