import Foundation
import TDLibKit

extension TelegramService {
    // MARK: - A5 編輯、刪除

    func properties(of m: Message) async -> MessageProperties? {
        try? await client.getMessageProperties(chatId: m.chatId, messageId: m.id)
    }

    func edit(_ m: Message, text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let content = InputMessageContent.inputMessageText(
            InputMessageText(clearDraft: false, linkPreviewOptions: nil,
                             text: FormattedText(entities: [], text: trimmed))
        )
        do {
            let edited = try await client.editMessageText(
                chatId: m.chatId, inputMessageContent: content, messageId: m.id, replyMarkup: nil
            )
            replaceLoaded(edited)
        } catch { report(error) }
    }

    /// revoke = true：對方那邊也刪除
    func delete(_ m: Message, revoke: Bool) async {
        do {
            _ = try await client.deleteMessages(chatId: m.chatId, messageIds: [m.id], revoke: revoke)
            messages[m.chatId]?.removeAll { $0.id == m.id }
        } catch { report(error) }
    }

    /// 訊息內容／編輯時間變了：Message 是不可變 struct，重新抓一次換上（只處理已載入的）
    func refreshMessage(chatId: Int64, messageId: Int64) {
        guard messages[chatId]?.contains(where: { $0.id == messageId }) == true else { return }
        Task {
            if let m = try? await client.getMessage(chatId: chatId, messageId: messageId) {
                replaceLoaded(m)
            }
        }
    }

    private func replaceLoaded(_ m: Message) {
        if let i = messages[m.chatId]?.firstIndex(where: { $0.id == m.id }) {
            messages[m.chatId]![i] = m
        }
        if chats[m.chatId]?.lastMessage?.id == m.id {
            chats[m.chatId]?.lastMessage = m
        }
    }

    // MARK: - A9 草稿

    static func draftText(_ d: DraftMessage?) -> String {
        if case .draftMessageContentText(let t)? = d?.content { return t.text.text }
        return ""
    }

    /// 存草稿（雲端同步到其他裝置）；空字串＝清除草稿。內容沒變就不送。
    func saveDraft(chatId: Int64, text: String, replyTo: Int64?) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (chats[chatId]?.draftText ?? "") != trimmed else { return }
        let draft: DraftMessage? = trimmed.isEmpty ? nil : DraftMessage(
            content: .draftMessageContentText(DraftMessageContentText(
                linkPreviewOptions: nil, text: FormattedText(entities: [], text: trimmed)
            )),
            date: Int(Foundation.Date().timeIntervalSince1970),
            effectId: 0,
            replyTo: replyTo.map {
                .inputMessageReplyToMessage(InputMessageReplyToMessage(
                    checklistTaskId: 0, messageId: $0, pollOptionId: "", quote: nil
                ))
            },
            suggestedPostInfo: nil
        )
        chats[chatId]?.draftText = trimmed
        _ = try? await client.setChatDraftMessage(chatId: chatId, draftMessage: draft, topicId: nil)
    }

    // MARK: - A10 正在輸入、上線狀態

    func handleChatAction(_ u: UpdateChatAction) {
        let sender: Int64
        switch u.senderId {
        case .messageSenderUser(let s): sender = s.userId
        case .messageSenderChat(let s): sender = s.chatId
        }
        if case .chatActionCancel = u.action {
            typing[u.chatId]?[sender] = nil
            return
        }
        let entry = TypingEntry(senderId: sender, action: u.action, at: Foundation.Date())
        typing[u.chatId, default: [:]][sender] = entry
        // TDLib 約 5 秒沒更新就該消失；6 秒後若還是同一筆就清掉
        Task {
            try? await Task.sleep(for: .seconds(6))
            if typing[u.chatId]?[sender] == entry { typing[u.chatId]?[sender] = nil }
        }
    }

    /// 「正在輸入…」等文字；沒人在動作就是 nil
    func typingText(chatId: Int64) -> String? {
        guard let entries = typing[chatId]?.values, !entries.isEmpty else { return nil }
        let isPrivate: Bool = { if case .chatTypePrivate? = chats[chatId]?.type { return true }; return false }()
        let first = entries.sorted { $0.at > $1.at }[0]
        let verb = Self.actionText(first.action)
        if isPrivate { return verb }
        if entries.count > 1 { return L("%d 人正在輸入…", entries.count) }
        let name = users[first.senderId].map { $0.firstName } ?? chats[first.senderId]?.title ?? ""
        return name.isEmpty ? verb : "\(name) \(verb)"
    }

    private static func actionText(_ a: ChatAction) -> String {
        switch a {
        case .chatActionUploadingPhoto: return L("正在傳送照片…")
        case .chatActionUploadingVideo, .chatActionRecordingVideo: return L("正在傳送影片…")
        case .chatActionUploadingDocument: return L("正在傳送檔案…")
        case .chatActionRecordingVoiceNote, .chatActionUploadingVoiceNote: return L("正在錄音…")
        case .chatActionChoosingSticker: return L("正在選貼圖…")
        default: return L("正在輸入…")
        }
    }

    /// 自己在打字時通知對方（官方 App 也會送）；呼叫端負責節流
    func sendTyping(chatId: Int64) {
        Task {
            _ = try? await client.sendChatAction(
                action: .chatActionTyping, businessConnectionId: "", chatId: chatId, topicId: nil
            )
        }
    }

    /// 私聊對象是否上線中（聊天列表頭像右下角綠點）
    func isOnline(chatId: Int64) -> Bool {
        guard case .chatTypePrivate(let p)? = chats[chatId]?.type,
              case .userStatusOnline? = userStatus[p.userId] else { return false }
        return !isSavedMessages(chatId)
    }

    /// 標題列副標題：正在輸入 > 上線狀態（私聊）／成員數（群組）／訂閱者數（頻道）
    func subtitle(chatId: Int64) -> String {
        if let t = typingText(chatId: chatId) { return t }
        guard let type = chats[chatId]?.type, !isSavedMessages(chatId) else { return "" }
        switch type {
        case .chatTypePrivate(let p):
            if case .userTypeBot? = users[p.userId]?.type { return L("機器人") }
            return statusText(userStatus[p.userId])
        case .chatTypeBasicGroup(let g):
            guard let n = basicGroupMembers[g.basicGroupId] else { return "" }
            return withOnline(L("%d 位成員", n), chatId: chatId)
        case .chatTypeSupergroup(let g):
            guard let n = supergroupMembers[g.supergroupId] else { return "" }
            return g.isChannel ? L("%d 位訂閱者", n) : withOnline(L("%d 位成員", n), chatId: chatId)
        case .chatTypeSecret(let s):
            return statusText(userStatus[s.userId])
        }
    }

    /// H2：「8 位成員, 2 人在線上」
    private func withOnline(_ base: String, chatId: Int64) -> String {
        guard let online = onlineMembers[chatId], online > 0 else { return base }
        return base + L("，%d 人在線上", online)
    }

    /// 個人資料頁也要用
    func statusText(userId: Int64) -> String {
        if case .userTypeBot? = users[userId]?.type { return L("機器人") }
        return statusText(userStatus[userId])
    }

    private func statusText(_ s: UserStatus?) -> String {
        switch s {
        case .userStatusOnline?: return L("上線中")
        case .userStatusOffline(let o)?:
            let d = Foundation.Date(timeIntervalSince1970: TimeInterval(o.wasOnline))
            let locale = LanguageManager.current.locale
            if Calendar.current.isDateInToday(d) {
                return L("最後上線 %@", d.formatted(.dateTime.hour().minute().locale(locale)))
            }
            return L("最後上線 %@", d.formatted(.dateTime.month().day().hour().minute().locale(locale)))
        case .userStatusRecently?: return L("最近上線")
        case .userStatusLastWeek?: return L("一週內上線")
        case .userStatusLastMonth?: return L("一個月內上線")
        default: return L("很久以前上線")
        }
    }

    /// 進聊天時補抓群組人數（之後靠 updateSupergroup／updateBasicGroup 更新）
    func loadMemberCount(chatId: Int64) {
        guard let type = chats[chatId]?.type else { return }
        Task {
            switch type {
            case .chatTypeSupergroup(let g) where supergroupMembers[g.supergroupId] == nil:
                if let sg = try? await client.getSupergroup(supergroupId: g.supergroupId) {
                    supergroupMembers[g.supergroupId] = sg.memberCount
                }
            case .chatTypeBasicGroup(let g) where basicGroupMembers[g.basicGroupId] == nil:
                if let bg = try? await client.getBasicGroup(basicGroupId: g.basicGroupId) {
                    basicGroupMembers[g.basicGroupId] = bg.memberCount
                }
            default: break
            }
        }
    }

    // MARK: - B2 靜音

    static func scopeKey(_ s: NotificationSettingsScope) -> String {
        switch s {
        case .notificationSettingsScopePrivateChats: return "private"
        case .notificationSettingsScopeGroupChats: return "group"
        case .notificationSettingsScopeChannelChats: return "channel"
        }
    }

    func isMuted(_ chat: ChatItem) -> Bool {
        if !chat.useDefaultMute { return chat.muteFor > 0 }
        let key: String
        switch chat.type {
        case .chatTypeSupergroup(let g)? where g.isChannel: key = "channel"
        case .chatTypeSupergroup?, .chatTypeBasicGroup?: key = "group"
        default: key = "private"
        }
        return (scopeMuteFor[key] ?? 0) > 0
    }
}
