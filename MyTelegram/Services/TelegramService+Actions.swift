import AppKit
import Foundation
import TDLibKit

/// 訊息右鍵選單（表情回應、拷貝連結、置頂、轉傳）與個人資料頁用到的動作
extension TelegramService {
    // MARK: - 媒體／檔案（拷貝媒體、另存為、在 Finder 中顯示）

    /// 拷貝媒體：把檔案放上剪貼簿（可貼到 Finder、其他聊天）；照片另外附上影像資料，可直接貼進文件、繪圖 App
    func copyMedia(_ file: File, isImage: Bool) async {
        guard let path = await fetch(file) else { return }
        let url = URL(fileURLWithPath: path)
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        if isImage, let tiff = NSImage(contentsOf: url)?.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
    }

    /// 拷貝主題：把去背後的影像放上剪貼簿（PNG 保留透明）
    func copyImage(_ image: CGImage) {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        if let tiff = rep.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
    }

    /// 另存為…：先決定存到哪（設定 → 下載：每次詢問，或直接存進下載資料夾），再（必要時下載後）把檔案複製過去
    func saveAs(_ file: File, suggestedName: String) async {
        guard let dest = DownloadFolder.destination(suggestedName: suggestedName) else { return }
        guard let path = await fetch(file) else { return }
        saveCopy(of: URL(fileURLWithPath: path), to: dest)
    }

    /// 複製到 destination(suggestedName:) 給的位置；沒跳面板直接存的話，用提示告訴使用者存到哪
    func saveCopy(of src: URL, to dest: URL) {
        do {
            try DownloadFolder.copy(src, to: dest)
            if !DownloadFolder.askEachTime {
                showToast(L("已儲存到「%@」", dest.deletingLastPathComponent().lastPathComponent))
            }
        } catch { lastError = error.localizedDescription }
    }

    /// 在 Finder 中顯示（檔案已下載才會出現這個選項）
    func revealInFinder(_ file: File) {
        guard let path = localPath(for: file) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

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
