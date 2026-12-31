#if DEBUG
import AppKit
import TDLibKit

/// README 截圖用的示範模式（只有 Debug 版有）：不連線、不讀 API 金鑰與本機帳號資料，
/// 用虛構的聯絡人與對話走正式版同一條 Update 處理流程。用法見 scripts/screenshots.sh。
@MainActor
enum DemoData {
    static let isOn = UserDefaults.standard.bool(forKey: "demo")
    /// 群組與頻道的 id 是負數，命令列參數不能用負號開頭，所以傳正數（1001 → -1001）
    static var openChatId: Int64 {
        let id = Int64(UserDefaults.standard.integer(forKey: "demoChat"))
        return id > 1000 ? -id : id
    }

    private static let meId: Int64 = 100
    private static let group: Int64 = -1001
    private static let channel: Int64 = -1002
    private static let family: Int64 = -1003
    private static let now = Int(Foundation.Date().timeIntervalSince1970)

    // MARK: - 載入

    static func load(into s: TelegramService) {
        let people: [(Int64, String, Bool)] = [
            (meId, "示範帳號", true), (201, "林小安", true), (202, "陳大文", true), (203, "Mia Chen", false),
            (204, "王師傅", false), (205, "Leo Wu", true), (206, "部署小幫手", false),
        ]
        let users = people.map { user($0.0, $0.1, online: $0.2) }
        let folders = [("工作", "Work", 11), ("家人", "Home", 12), ("機器人", "Bots", 13)].map { name, icon, id in
            ChatFolderInfo(colorId: 0, hasMyInviteLinks: false, icon: ChatFolderIcon(name: icon), id: id, isShareable: false,
                           name: ChatFolderName(animateCustomEmoji: false, text: plain(name)))
        }
        var updates: [Update] = users.map { .updateUser(UpdateUser(user: $0)) }
        updates.append(.updateChatFolders(UpdateChatFolders(areTagsEnabled: false, chatFolders: folders, mainChatListPosition: 0)))

        let history = messages()
        let chats: [(Int64, String, Int, Bool, [Int])] = [
            (group, "產品開發小組", 0, true, [11]), (206, "部署小幫手", 0, true, [11, 13]), (201, "林小安", 0, false, [11]),
            (channel, "Swift 技術週報", 12, false, [11]), (family, "週末爬山團", 3, false, [12]), (205, "Leo Wu", 1, false, [11]),
            (203, "Mia Chen", 0, false, [12]), (202, "陳大文", 0, false, [11]), (204, "王師傅", 0, false, [12]), (meId, "示範帳號", 0, false, []),
        ]
        for (i, c) in chats.enumerated() {
            let lists: [ChatList] = [.chatListMain] + c.4.map { .chatListFolder(ChatListFolder(chatFolderId: $0)) }
            updates.append(.updateNewChat(UpdateNewChat(chat: chat(c.0, c.1, unread: c.2, last: history[c.0]?.last))))
            for l in lists {
                let order = TdInt64(Int64(1000 - i) + (c.3 ? 100_000 : 0))
                updates.append(.updateChatPosition(UpdateChatPosition(
                    chatId: c.0, position: ChatPosition(isPinned: c.3, list: l, order: order, source: nil))))
            }
        }
        updates.append(.updateChatOnlineMemberCount(UpdateChatOnlineMemberCount(chatId: group, onlineMemberCount: 4)))
        s.loadDemo(me: users[0], updates: updates, messages: history, members: [1001: 8, 1002: 2480, 1003: 6],
                   unread: [.main: 3, .folder(11): 2, .folder(12): 1])
    }

    // MARK: - 對話內容

    private static func messages() -> [Int64: [Message]] {
        var out: [Int64: [Message]] = [:]
        func add(_ chat: Int64, _ from: Int64, _ minsAgo: Int, _ content: MessageContent, reply: Int? = nil,
                 reactions: [(String, Int, Bool)] = [], buttons: [[(String, ButtonStyle)]] = []) {
            let n = (out[chat]?.count ?? 0) + 1
            out[chat, default: []].append(message(chat, id: Int64(n) << 20, from: from, date: now - minsAgo * 60, content: content,
                                                  replyTo: reply.map { Int64($0) << 20 }, reactions: reactions, buttons: buttons))
        }
        add(group, 201, 42, text("早安！新版的聊天列表設計稿好了，大家幫忙看一下 🙌"))
        add(group, 201, 41, photo("淺色與深色都有調整"), reactions: [("👍", 4, true), ("🔥", 2, false)])
        add(group, 205, 36, text("資料夾分頁很清楚，未讀數字也好讀"))
        add(group, meId, 33, text("我來接切換聊天的效能：先顯示本機歷史，再補網路資料"), reply: 1)
        add(group, 202, 28, document("API-規格書-v2.pdf", bytes: 2_480_000))
        add(group, 202, 27, text("規格書更新了，訊息同步的部分在第 3 章"))
        add(group, meId, 12, text("收到，今天下班前給大家測試版"), reactions: [("❤", 3, false)])
        add(group, 201, 6, text("太好了，那我先準備測試清單 ✅"), reply: 7)

        add(206, 206, 64, text("測試環境部署完成\n版本：demo-1.4.0\n耗時：2 分 18 秒"))
        add(206, meId, 60, text("跑一次回歸測試"))
        add(206, 206, 52, text("回歸測試結果\n通過 128 項，失敗 0 項"), reactions: [("👍", 1, true)])
        add(206, 206, 15, text("示範專案 demo-1.4.0 等待核准\n要發佈到正式環境嗎？"),
            buttons: [[("核准發佈", .buttonStyleSuccess), ("先不要", .buttonStyleDanger)], [("查看變更內容", .buttonStyleDefault)]])

        add(201, 201, 95, text("下午的會議改到三點可以嗎？"))
        add(201, meId, 92, text("可以，我先把畫面準備好"))
        add(201, 201, 20, text("謝謝！那等等見 👋"))
        add(channel, 205, 130, text("本週主題：SwiftUI 長列表的捲動效能"))
        add(family, 203, 150, text("週六早上七點集合，記得帶水"))
        add(205, 205, 170, text("測試版裝好了，手感很順"))
        add(203, 203, 300, text("照片晚點傳給你"))
        add(202, meId, 420, text("合約我看完了，沒問題"))
        add(204, 204, 1500, text("冷氣修好了，有問題再跟我說"))
        add(meId, meId, 2900, text("待辦：整理截圖"))
        return out
    }

    // MARK: - 建構工具

    private static func plain(_ s: String) -> FormattedText { FormattedText(entities: [], text: s) }
    private static func text(_ s: String) -> MessageContent {
        .messageText(MessageText(linkPreview: nil, linkPreviewOptions: nil, text: plain(s)))
    }

    private static func file(_ id: Int, path: String, size: Int64) -> File {
        File(expectedSize: size, id: id,
             local: LocalFile(canBeDeleted: false, canBeDownloaded: true, downloadOffset: 0, downloadedPrefixSize: size, downloadedSize: size,
                              isDownloadingActive: false, isDownloadingCompleted: true, path: path),
             remote: RemoteFile(id: "", isUploadingActive: false, isUploadingCompleted: true, uniqueId: "demo\(id)", uploadedSize: size), size: size)
    }

    private static func document(_ name: String, bytes: Int64) -> MessageContent {
        .messageDocument(MessageDocument(caption: plain(""), document: Document(
            document: file(9001, path: "/dev/null", size: bytes), fileName: name, mimeType: "application/pdf", minithumbnail: nil, thumbnail: nil)))
    }

    /// 現場畫一張抽象的介面設計稿，不使用任何真實照片
    private static func photo(_ caption: String) -> MessageContent {
        let img = NSImage(size: NSSize(width: 960, height: 540), flipped: true) { r in
            drawMockup(in: r)
            return true
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("foldlock-demo.png")
        if let t = img.tiffRepresentation, let rep = NSBitmapImageRep(data: t) {
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
        let size = PhotoSize(height: 540, photo: file(9002, path: url.path, size: 200_000), progressiveSizes: [], type: "x", width: 960)
        return .messagePhoto(MessagePhoto(caption: plain(caption), hasSpoiler: false, isSecret: false,
                                          photo: Photo(hasStickers: false, minithumbnail: nil, sizes: [size]),
                                          showCaptionAboveMedia: false, video: nil))
    }

    nonisolated private static func drawMockup(in r: NSRect) {
        let top = NSColor(red: 0.36, green: 0.62, blue: 0.95, alpha: 1), bottom = NSColor(red: 0.45, green: 0.80, blue: 0.62, alpha: 1)
        NSGradient(starting: top, ending: bottom)?.draw(in: r, angle: 35)
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: NSColor, _ radius: CGFloat) {
            c.setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: radius, yRadius: radius).fill()
        }
        let dots: [NSColor] = [.systemOrange, .systemTeal, .systemPurple, .systemPink, .systemBlue]
        for dark in [false, true] {
            let x: CGFloat = dark ? 500 : 70
            box(x, 60, 390, 420, dark ? NSColor(white: 0.13, alpha: 1) : .white, 20)
            for i in 0..<5 {
                let y = 90 + CGFloat(i) * 74
                if i == 1 { box(x + 14, y - 10, 362, 66, NSColor(red: 0.31, green: 0.64, blue: 0.27, alpha: 1), 12) }
                box(x + 26, y, 46, 46, dots[i], 23)
                let ink = NSColor(white: dark || i == 1 ? 1 : 0, alpha: 1)
                box(x + 88, y + 5, CGFloat(130 + i * 17 % 50), 12, ink.withAlphaComponent(0.75), 6)
                box(x + 88, y + 27, 210, 10, ink.withAlphaComponent(0.28), 5)
            }
        }
    }

    private static func user(_ id: Int64, _ name: String, online: Bool) -> User {
        User(accentColorId: Int(id % 7), activeStoryState: nil, addedToAttachmentMenu: false, backgroundCustomEmojiId: 0, emojiStatus: nil,
             firstName: name, haveAccess: true, id: id, isCloseFriend: false, isContact: true, isMutualContact: true, isPremium: false,
             isSupport: false, languageCode: "", lastName: "", paidMessageStarCount: 0, phoneNumber: "", profileAccentColorId: -1,
             profileBackgroundCustomEmojiId: 0, profilePhoto: nil, restrictionInfo: nil, restrictsNewChats: false,
             status: online ? .userStatusOnline(UserStatusOnline(expires: now + 3600))
                 : .userStatusRecently(UserStatusRecently(byMyPrivacySettings: false)),
             type: .userTypeRegular, upgradedGiftColors: nil, usernames: nil, verificationStatus: nil)
    }

    private static func chat(_ id: Int64, _ title: String, unread: Int, last: Message?) -> Chat {
        let type: ChatType = id > 0 ? .chatTypePrivate(ChatTypePrivate(userId: id))
            : .chatTypeSupergroup(ChatTypeSupergroup(isChannel: id == channel, supergroupId: -id))
        let notify = ChatNotificationSettings(
            disableMentionNotifications: false, disablePinnedMessageNotifications: false, muteFor: 0, muteStories: false, showPreview: true,
            showStoryPoster: true, soundId: 0, storySoundId: 0, useDefaultDisableMentionNotifications: true,
            useDefaultDisablePinnedMessageNotifications: true, useDefaultMuteFor: true, useDefaultMuteStories: true, useDefaultShowPreview: true,
            useDefaultShowStoryPoster: true, useDefaultSound: true, useDefaultStorySound: true)
        let permissions = ChatPermissions(
            canAddLinkPreviews: true, canChangeInfo: true, canCreateTopics: true, canEditTag: true, canInviteUsers: true, canPinMessages: true,
            canReactToMessages: true, canSendAudios: true, canSendBasicMessages: true, canSendDocuments: true, canSendOtherMessages: true,
            canSendPhotos: true, canSendPolls: true, canSendVideoNotes: true, canSendVideos: true, canSendVoiceNotes: true)
        return Chat(
            accentColorId: Int(abs(id) % 7), actionBar: nil,
            availableReactions: .chatAvailableReactionsAll(ChatAvailableReactionsAll(maxReactionCount: 11)),
            background: nil, backgroundCustomEmojiId: 0, blockList: nil, businessBotManageBar: nil, canBeDeletedForAllUsers: false,
            canBeDeletedOnlyForSelf: true, canBeReported: false, chatLists: [], clientData: "", defaultDisableNotification: false,
            draftMessage: nil, emojiStatus: nil, hasProtectedContent: false, hasScheduledMessages: false, hasWelcomeMessages: false, id: id,
            isMarkedAsUnread: false, isTranslatable: false, lastMessage: last, lastReadInboxMessageId: unread > 0 ? 0 : 1 << 50,
            lastReadOutboxMessageId: 1 << 50, messageAutoDeleteTime: 0, messageSenderId: nil, notificationSettings: notify,
            pendingJoinRequests: nil, permissions: permissions, photo: nil, positions: [], profileAccentColorId: -1,
            profileBackgroundCustomEmojiId: 0, replyMarkupMessageId: 0, theme: nil, title: title, type: type, unreadCount: unread,
            unreadMentionCount: 0, unreadPollVoteCount: 0, unreadReactionCount: 0, upgradedGiftColors: nil,
            videoChat: VideoChat(defaultParticipantId: nil, groupCallId: 0, hasParticipants: false), viewAsTopics: false)
    }

    private static func message(_ chat: Int64, id: Int64, from: Int64, date: Int, content: MessageContent, replyTo: Int64?,
                                reactions: [(String, Int, Bool)], buttons: [[(String, ButtonStyle)]]) -> Message {
        var info: MessageInteractionInfo?
        if !reactions.isEmpty {
            let list = reactions.map { r in
                MessageReaction(isChosen: r.2, recentSenderIds: [], totalCount: r.1,
                                type: .reactionTypeEmoji(ReactionTypeEmoji(emoji: r.0)), usedSenderId: nil)
            }
            info = MessageInteractionInfo(
                forwardCount: 0,
                reactions: MessageReactions(areTags: false, canGetAddedReactions: false, paidReactors: [], reactions: list),
                replyInfo: nil, viewCount: 0)
        }
        var markup: ReplyMarkup?
        if !buttons.isEmpty {
            let rows = buttons.map { row in
                row.map { b in
                    InlineKeyboardButton(iconCustomEmojiId: 0, style: b.1, text: b.0,
                                         type: .inlineKeyboardButtonTypeCallback(InlineKeyboardButtonTypeCallback(data: Data())))
                }
            }
            markup = .replyMarkupInlineKeyboard(ReplyMarkupInlineKeyboard(forceReply: false, rows: rows))
        }
        let reply: MessageReplyTo? = replyTo.map {
            .messageReplyToMessage(MessageReplyToMessage(chatId: chat, checklistTaskId: 0, content: nil, messageId: $0, origin: nil,
                                                         originSendDate: 0, pollOptionId: "", quote: nil))
        }
        return Message(
            authorSignature: "", autoDeleteIn: 0, canBeSaved: true, chatId: chat, chatInstance: 0, containsUnreadMention: false,
            containsUnreadPollVotes: false, content: content, date: date, editDate: 0, effectId: 0, ephemeralContent: nil,
            ephemeralMessageId: 0, factCheck: nil, forwardInfo: nil, guestBotCallerId: nil, hasTimestampedMedia: false, id: id,
            importInfo: nil, interactionInfo: info, isChannelPost: chat == channel, isFromOffline: false, isOutgoing: from == meId,
            isPaidGramSuggestedPost: false, isPaidStarSuggestedPost: false, isPinned: false, mediaAlbumId: 0, paidMessageStarCount: 0,
            receiverId: nil, replyMarkup: markup, replyTo: reply, restrictionInfo: nil, schedulingState: nil, selfDestructIn: 0,
            selfDestructType: nil, senderBoostCount: 0, senderBusinessBotUserId: 0,
            senderId: .messageSenderUser(MessageSenderUser(userId: from)), senderTag: "", sendingState: nil, suggestedPostInfo: nil,
            summaryLanguageCode: "", topicId: nil, unreadReactions: [], viaBotUserId: 0)
    }

    // MARK: - 截圖

    /// 指定 -demoShot 時：等畫面穩定後擷取自己的視窗存成 PNG 並結束（擷取自家視窗不需要螢幕錄製權限）
    static func captureAndQuit() {
        guard let path = UserDefaults.standard.string(forKey: "demoShot") else { return }
        Task {
            try? await Task.sleep(for: .seconds(2))
            guard let w = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) }) else { _exit(2) }
            NSApp.activate(ignoringOtherApps: true)
            w.setFrame(NSRect(x: 60, y: 60, width: 1180, height: 760), display: true)
            w.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .seconds(4))
            typealias Fn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            // 8 = 只擷取這個視窗；1|8 = 去掉陰影＋最佳解析度
            guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
                  let img = unsafeBitCast(sym, to: Fn.self)(.null, 8, UInt32(w.windowNumber), 1 | 8)?.takeRetainedValue(),
                  let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else { _exit(3) }
            do { try png.write(to: URL(fileURLWithPath: path)) } catch { _exit(4) }
            _exit(0) // 跳過 C++ 解構，TDLib 執行緒還在跑時 exit() 會當掉
        }
    }
}
#endif
