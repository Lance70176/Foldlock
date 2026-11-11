import AppKit
import Foundation
import TDLibKit

/// 訊息右鍵選單（表情回應、拷貝連結、置頂、轉傳）與個人資料頁用到的動作
extension TelegramService {
    // MARK: - 表情回應

    /// 選單上方那排表情：這則訊息可用的常用表情（排除需要 Premium 的）；查不到就用預設
    func quickReactions(for m: Message) async -> [String] {
        let fallback = ["👍", "❤️", "🔥", "😂", "😮", "😢", "👎", "🎉"]
        guard let r = try? await client.getMessageAvailableReactions(chatId: m.chatId, messageId: m.id, rowSize: 8)
        else { return fallback }
        var seen = Set<String>()
        let emojis = (r.topReactions + r.recentReactions + r.popularReactions)
            .filter { !$0.needsPremium }
            .compactMap { a -> String? in
                if case .reactionTypeEmoji(let e) = a.type { return e.emoji }
                return nil
            }
            .filter { seen.insert($0).inserted }
        return emojis.isEmpty ? fallback : Array(emojis.prefix(8))
    }

    /// 點表情：已選過就收回，沒選過就加上
    func toggleReaction(_ m: Message, emoji: String) async {
        let type = ReactionType.reactionTypeEmoji(ReactionTypeEmoji(emoji: emoji))
        let chosen = m.interactionInfo?.reactions?.reactions.contains { $0.type == type && $0.isChosen } ?? false
        do {
            if chosen {
                _ = try await client.removeMessageReaction(chatId: m.chatId, messageId: m.id, reactionType: type)
            } else {
                _ = try await client.addMessageReaction(
                    chatId: m.chatId, isBig: false, messageId: m.id, reactionType: type, updateRecentReactions: true
                )
            }
            refreshMessage(chatId: m.chatId, messageId: m.id)
        } catch { report(error) }
    }

    // MARK: - 拷貝連結、置頂、轉傳

    func copyLink(_ m: Message) async {
        do {
            let link = try await client.getMessageLink(
                chatId: m.chatId, checklistTaskId: 0, forAlbum: false, inMessageThread: false,
                mediaTimestamp: 0, messageId: m.id, pollOptionId: ""
            )
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(link.link, forType: .string)
        } catch { report(error) }
    }

    func setPinned(_ m: Message, pinned: Bool) async {
        do {
            if pinned {
                _ = try await client.pinChatMessage(chatId: m.chatId, disableNotification: true,
                                                    messageId: m.id, onlyForSelf: false)
            } else {
                _ = try await client.unpinChatMessage(chatId: m.chatId, messageId: m.id)
            }
            refreshMessage(chatId: m.chatId, messageId: m.id)
        } catch { report(error) }
    }

    func forward(_ m: Message, to chatId: Int64) async {
        do {
            _ = try await client.forwardMessages(
                chatId: chatId, fromChatId: m.chatId, messageIds: [m.id], options: nil,
                removeCaption: false, sendCopy: false, topicId: nil
            )
        } catch { report(error) }
    }

    // MARK: - 個人資料頁

    func fullInfo(userId: Int64) async -> UserFullInfo? {
        try? await client.getUserFullInfo(userId: userId)
    }

    /// 共同群組；會順便讓 TDLib 送出這些聊天的 updateNewChat，所以標題、頭像拿得到
    func groupsInCommon(userId: Int64) async -> [Int64] {
        (try? await client.getGroupsInCommon(limit: 50, offsetChatId: 0, userId: userId))?.chatIds ?? []
    }

    /// 拿不到 users 快取時補抓
    func loadUser(_ userId: Int64) async {
        guard users[userId] == nil, let u = try? await client.getUser(userId: userId) else { return }
        users[userId] = u
        userStatus[userId] = u.status
    }
}
