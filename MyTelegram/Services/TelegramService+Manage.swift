import Foundation
import TDLibKit

/// B1 聊天右鍵選單、A15 置頂訊息、A14 搜尋
extension TelegramService {
    // MARK: - B1 置頂、靜音、未讀、封存、資料夾、清除、刪除／退出

    func setChatPinned(_ chatId: Int64, in list: ChatListKey, pinned: Bool) async {
        do {
            _ = try await client.toggleChatIsPinned(chatId: chatId, chatList: list.tdList, isPinned: pinned)
        } catch { report(error) }
    }

    /// seconds = 0 解除靜音；很大的值（> 366 天）＝永久靜音
    func setMute(_ chatId: Int64, seconds: Int) async {
        guard let s = chats[chatId]?.notificationSettings else { return }
        let new = ChatNotificationSettings(
            disableMentionNotifications: s.disableMentionNotifications,
            disablePinnedMessageNotifications: s.disablePinnedMessageNotifications,
            muteFor: seconds,
            muteStories: s.muteStories,
            showPreview: s.showPreview,
            showStoryPoster: s.showStoryPoster,
            soundId: s.soundId,
            storySoundId: s.storySoundId,
            useDefaultDisableMentionNotifications: s.useDefaultDisableMentionNotifications,
            useDefaultDisablePinnedMessageNotifications: s.useDefaultDisablePinnedMessageNotifications,
            useDefaultMuteFor: false,
            useDefaultMuteStories: s.useDefaultMuteStories,
            useDefaultShowPreview: s.useDefaultShowPreview,
            useDefaultShowStoryPoster: s.useDefaultShowStoryPoster,
            useDefaultSound: s.useDefaultSound,
            useDefaultStorySound: s.useDefaultStorySound
        )
        do {
            _ = try await client.setChatNotificationSettings(chatId: chatId, notificationSettings: new)
        } catch { report(error) }
    }

    /// 標示為已讀：讀到最後一則、清掉 @提及、取消「標示為未讀」
    func markChatRead(_ chatId: Int64) async {
        if let last = chats[chatId]?.lastMessage {
            _ = try? await client.viewMessages(chatId: chatId, forceRead: true, messageIds: [last.id], source: nil)
        }
        _ = try? await client.readAllChatMentions(chatId: chatId)
        if chats[chatId]?.isMarkedAsUnread == true {
            _ = try? await client.toggleChatIsMarkedAsUnread(chatId: chatId, isMarkedAsUnread: false)
        }
    }

    /// 全部標示為已讀：這個列表（全部／封存／某個資料夾）裡有未讀、@提及或「標示為未讀」的聊天
    func markAllRead(in list: ChatListKey) async {
        let targets = sortedChats(in: list).filter { $0.unreadCount > 0 || $0.unreadMentionCount > 0 || $0.isMarkedAsUnread }
        for c in targets { await markChatRead(c.id) }
    }

    func markChatUnread(_ chatId: Int64) async {
        do {
            _ = try await client.toggleChatIsMarkedAsUnread(chatId: chatId, isMarkedAsUnread: true)
        } catch { report(error) }
    }

    /// 封存 ↔ 取消封存（主列表與封存列表二選一）
    func setArchived(_ chatId: Int64, archived: Bool) async {
        do {
            _ = try await client.addChatToList(chatId: chatId, chatList: archived ? .chatListArchive : .chatListMain)
        } catch { report(error) }
    }

    /// 加入／移出資料夾：讀出整個資料夾設定，改 includedChatIds 後整份寫回
    func setInFolder(_ chatId: Int64, folderId: Int, include: Bool) async {
        do {
            let f = try await client.getChatFolder(chatFolderId: folderId)
            var included = f.includedChatIds.filter { $0 != chatId }
            var excluded = f.excludedChatIds.filter { $0 != chatId }
            var pinned = f.pinnedChatIds
            if include {
                included.append(chatId)
            } else {
                pinned.removeAll { $0 == chatId }
                // 資料夾若是「依類型自動包含」，要列入排除清單才移得掉
                excluded.append(chatId)
            }
            let edited = ChatFolder(
                colorId: f.colorId,
                excludeArchived: f.excludeArchived,
                excludeMuted: f.excludeMuted,
                excludeRead: f.excludeRead,
                excludedChatIds: excluded,
                icon: f.icon,
                includeBots: f.includeBots,
                includeChannels: f.includeChannels,
                includeContacts: f.includeContacts,
                includeGroups: f.includeGroups,
                includeNonContacts: f.includeNonContacts,
                includedChatIds: included,
                isShareable: f.isShareable,
                name: f.name,
                pinnedChatIds: pinned
            )
            _ = try await client.editChatFolder(chatFolderId: folderId, folder: edited)
        } catch { report(error) }
    }

    /// 清除聊天紀錄（聊天本身留著）
    func clearHistory(_ chatId: Int64, revoke: Bool) async {
        do {
            _ = try await client.deleteChatHistory(chatId: chatId, removeFromChatList: false, revoke: revoke)
            messages[chatId] = []
        } catch { report(error) }
    }

    /// 群組／頻道：退出；私聊：刪除聊天（revoke = 對方那邊也刪）
    func leaveOrDelete(_ chatId: Int64, revoke: Bool) async {
        do {
            switch chats[chatId]?.type {
            case .chatTypeBasicGroup?, .chatTypeSupergroup?:
                _ = try await client.leaveChat(chatId: chatId)
            case .chatTypeSecret(let s)?:
                _ = try? await client.closeSecretChat(secretChatId: s.secretChatId)
                _ = try await client.deleteChatHistory(chatId: chatId, removeFromChatList: true, revoke: true)
            default:
                _ = try await client.deleteChatHistory(chatId: chatId, removeFromChatList: true, revoke: revoke)
            }
        } catch { report(error) }
    }

    func isGroupOrChannel(_ c: ChatItem) -> Bool {
        switch c.type {
        case .chatTypeBasicGroup?, .chatTypeSupergroup?: return true
        default: return false
        }
    }

    func isChannel(_ c: ChatItem) -> Bool {
        if case .chatTypeSupergroup(let g)? = c.type { return g.isChannel }
        return false
    }

    /// 預覽：抓最近幾則，不開啟聊天、不標記已讀
    func previewHistory(_ chatId: Int64) async -> [Message] {
        let res = try? await client.getChatHistory(chatId: chatId, fromMessageId: 0, limit: 30, offset: 0, onlyLocal: false)
        return (res?.messages ?? []).reversed()
    }

    // MARK: - A15 置頂訊息

    func pinnedMessage(_ chatId: Int64) async -> Message? {
        try? await client.getChatPinnedMessage(chatId: chatId)
    }

    // MARK: - A14 搜尋

    /// 聊天內搜尋（新 → 舊）
    func searchInChat(_ chatId: Int64, query: String) async -> [Message] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        let res = try? await client.searchChatMessages(
            chatId: chatId, filter: nil, fromMessageId: 0, limit: 100, offset: 0,
            query: q, senderId: nil, topicId: nil
        )
        return res?.messages ?? []
    }

    /// 全域訊息搜尋（所有聊天）
    func searchAllMessages(_ query: String) async -> [Message] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        let res = try? await client.searchMessages(
            chatList: nil, chatTypeFilter: nil, filter: nil, limit: 40,
            maxDate: 0, minDate: 0, offset: "", query: q
        )
        return res?.messages ?? []
    }

    /// 跳到某則訊息前確保它已載入：不在目前範圍就以它為中心載一段
    func ensureLoaded(chatId: Int64, messageId: Int64) async {
        if messages[chatId]?.contains(where: { $0.id == messageId }) == true { return }
        guard let res = try? await client.getChatHistory(
            chatId: chatId, fromMessageId: messageId, limit: 40, offset: -20, onlyLocal: false
        ) else { return }
        var merged = Dictionary(uniqueKeysWithValues: (messages[chatId] ?? []).map { ($0.id, $0) })
        for m in res.messages ?? [] { merged[m.id] = m }
        messages[chatId] = merged.values.sorted { $0.id < $1.id }
        // 中間有斷層，往上捲時要能繼續載更早的
        reachedStart.remove(chatId)
    }
}
