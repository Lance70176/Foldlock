import Foundation
import TDLibKit

/// D4 秘密聊天：端對端加密由 TDLib 處理，這裡只負責建立／關閉、狀態、自毀計時
extension TelegramService {
    /// 自毀計時選項（秒）；0 = 關閉
    static let selfDestructOptions: [Int] = [0, 1, 2, 3, 5, 10, 15, 30, 60, 3600, 86400, 604800]

    static func selfDestructLabel(_ s: Int) -> String {
        switch s {
        case 0: return L("不自毀")
        case ..<60: return L("%d 秒", s)
        case ..<3600: return L("%d 分鐘", s / 60)
        case ..<86400: return L("%d 小時", s / 3600)
        case ..<604800: return L("%d 天", s / 86400)
        default: return L("%d 週", s / 604800)
        }
    }

    func isSecret(_ chatId: Int64) -> Bool {
        if case .chatTypeSecret? = chats[chatId]?.type { return true }
        return false
    }

    /// 這個聊天的秘密聊天狀態（不是秘密聊天回傳 nil）
    func secretChat(of chatId: Int64) -> SecretChat? {
        guard case .chatTypeSecret(let s)? = chats[chatId]?.type else { return nil }
        return secretChats[s.secretChatId]
    }

    /// 跟某人還沒結束的秘密聊天（有就直接打開，不重複建立）
    func openSecretChat(with userId: Int64) -> Int64? {
        chats.values.first { c in
            guard case .chatTypeSecret(let s)? = c.type, s.userId == userId else { return false }
            if case .secretChatStateClosed? = secretChats[s.secretChatId]?.state { return false }
            return true
        }?.id
    }

    /// 開始秘密聊天：已有就打開；沒有就建立（對方上線後才完成金鑰交換）
    func startSecretChat(with userId: Int64) async {
        if let existing = openSecretChat(with: userId) {
            NotificationCenter.default.post(name: .openChat, object: nil, userInfo: ["chatId": existing])
            return
        }
        do {
            let chat = try await client.createNewSecretChat(userId: userId)
            NotificationCenter.default.post(name: .openChat, object: nil, userInfo: ["chatId": chat.id])
        } catch { report(error) }
    }

    func closeSecretChat(_ chatId: Int64) async {
        guard case .chatTypeSecret(let s)? = chats[chatId]?.type else { return }
        do {
            _ = try await client.closeSecretChat(secretChatId: s.secretChatId)
        } catch { report(error) }
    }

    /// 自毀計時：之後送出的訊息，對方讀了之後幾秒自動刪除（雙方都刪）
    func setSelfDestruct(_ chatId: Int64, seconds: Int) async {
        do {
            _ = try await client.setChatMessageAutoDeleteTime(chatId: chatId, messageAutoDeleteTime: seconds)
        } catch { report(error) }
    }
}
