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

    /// 選好轉傳對象：跳到那個聊天，訊息掛在輸入框上方等送出
    func startForward(_ ms: [Message], to chatId: Int64) {
        pendingForward[chatId] = ms
        NotificationCenter.default.post(name: .openChat, object: nil, userInfo: ["chatId": chatId])
    }

    /// 真的轉傳（同一個來源聊天的訊息一次送）
    func forward(_ ms: [Message], to chatId: Int64) async {
        let groups = Dictionary(grouping: ms, by: \.chatId)
        for (from, list) in groups {
            do {
                _ = try await client.forwardMessages(
                    chatId: chatId, fromChatId: from, messageIds: list.map(\.id).sorted(), options: nil,
                    removeCaption: false, sendCopy: false, topicId: nil
                )
            } catch { report(error) }
        }
    }

    /// 可以轉傳過去的聊天（秘密聊天不行）；「儲存的訊息」排第一
    func forwardTargets(matching search: String) -> [ChatItem] {
        var all = sortedChats(in: .main).filter {
            if case .chatTypeSecret? = $0.type { return false }
            return true
        }
        if let i = all.firstIndex(where: { isSavedMessages($0.id) }) { all.insert(all.remove(at: i), at: 0) }
        guard !search.isEmpty else { return all }
        return all.filter { (isSavedMessages($0.id) ? L("儲存的訊息") : $0.title).localizedCaseInsensitiveContains(search) }
    }

    // MARK: - @提及

    /// 群組裡可以 @ 的成員（不含自己）
    func mentionCandidates(chatId: Int64, query: String) async -> [User] {
        guard let r = try? await client.searchChatMembers(
            chatId: chatId, filter: .chatMembersFilterMention(ChatMembersFilterMention(topicId: nil)),
            limit: 20, query: query
        ) else { return [] }
        var out: [User] = []
        for m in r.members {
            guard case .messageSenderUser(let s) = m.memberId, s.userId != me?.id else { continue }
            if users[s.userId] == nil { await loadUser(s.userId) }
            if let u = users[s.userId] { out.append(u) }
        }
        return out
    }

    // MARK: - 個人資料頁

    func fullInfo(userId: Int64) async -> UserFullInfo? {
        try? await client.getUserFullInfo(userId: userId)
    }

    /// 共同群組；會順便讓 TDLib 送出這些聊天的 updateNewChat，所以標題、頭像拿得到
    func groupsInCommon(userId: Int64) async -> [Int64] {
        (try? await client.getGroupsInCommon(limit: 50, offsetChatId: 0, userId: userId))?.chatIds ?? []
    }

    private static var requestedChats = Set<Int64>()

    /// 不在聊天列表裡的聊天（例如轉傳來源頻道）：getChat 會讓 TDLib 送 updateNewChat，名字就有了
    func loadChat(_ chatId: Int64) async {
        guard chats[chatId] == nil, !Self.requestedChats.contains(chatId) else { return }
        Self.requestedChats.insert(chatId)
        _ = try? await client.getChat(chatId: chatId)
    }

    /// 拿不到 users 快取時補抓
    func loadUser(_ userId: Int64) async {
        guard users[userId] == nil, let u = try? await client.getUser(userId: userId) else { return }
        users[userId] = u
        userStatus[userId] = u.status
    }
}
