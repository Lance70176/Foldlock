import AppKit
import SwiftUI
import TDLibKit
import UniformTypeIdentifiers

struct ChatView: View {
    @EnvironmentObject private var telegram: TelegramService
    @EnvironmentObject private var lock: AppLockManager
    let chat: ChatItem
    @State private var draft = ""
    /// 正在回覆的訊息（輸入框上方顯示預覽）
    @State private var replyingTo: Message?
    /// 圖片檢視器正在看哪一則（nil = 沒開）
    @State private var viewingPhoto: Int64?
    /// 設定 → 一般 → 訊息文字大小（⌘= ⌘- ⌘0 也能調）
    @AppStorage(ChatFontSize.key) private var fontSize = ChatFontSize.default
    /// 設成 true → 輸入框取得焦點（ComposerTextView 處理完會改回 false）
    @State private var composerFocused = false

    // A2：待送出的附件（選檔、拖放、⌘V 貼上）
    @State private var attachments: [URL] = []
    @State private var dropTargeted = false
    @State private var pasteMonitor: Any?

    // A1／A7：捲動狀態
    /// 最底部是否在畫面內（決定要不要顯示「跳到最新」、新訊息要不要自動捲到底）
    @State private var atBottom = true
    @State private var didInitialScroll = false
    /// 初次定位完成後才允許「捲到頂端自動載入更早訊息」，避免一打開就觸發
    @State private var readyForOlder = false
    /// 打開聊天當下「已讀到哪一則」；之後的對方訊息前面放「未讀訊息」分隔線
    @State private var unreadAnchor: Int64?

    // A5：編輯、刪除
    @State private var editing: Message?
    /// 進入編輯前輸入框的內容（編輯完或取消後還原）
    @State private var draftBeforeEdit = ""
    @State private var deleting: Message?
    @State private var deleteProps: MessageProperties?
    /// 多選模式：勾選的訊息 id（nil = 沒在多選）
    @State private var selectedIds: Set<Int64>?
    @State private var showSelectionForward = false

    // @提及：輸入框打 @ 時跳出的成員清單
    @State private var mentionResults: [User] = []
    @State private var mentionIndex = 0
    @State private var mentionTask: Task<Void, Never>?
    /// 輸入框游標（UTF-16）：@ 可以打在文字中間，只看游標前面
    @State private var caret = 0
    @State private var caretRequest: Int?
    /// 選過、沒有 username 的人：送出時把名字標成提及連結
    @State private var nameMentions: [NameMention] = []
    struct NameMention { let name: String; let userId: Int64 }
    /// 個人資料頁顯示的使用者
    @State private var profileUser: ProfileTarget?
    @State private var showGroupInfo = false
    @State private var showKey = false
    @AppStorage(MessageLayoutStyle.key) private var layout = MessageLayoutStyle.flat
    @AppStorage(ChatBackgroundStyle.key) private var bgStyle = ChatBackgroundStyle.none

    struct ProfileTarget: Identifiable { let id: Int64 }

    /// 私聊對象的 user id（標題列「資訊」按鈕用）
    private var peerUserId: Int64? {
        if case .chatTypePrivate(let p)? = chat.type, !telegram.isSavedMessages(chat.id) { return p.userId }
        if case .chatTypeSecret(let s)? = chat.type { return s.userId }
        return nil
    }

    /// H3：聊天資訊（私聊 → 個人資料；群組／頻道 → 群組資訊面板）
    private func openInfo() {
        if let uid = peerUserId {
            profileUser = ProfileTarget(id: uid)
        } else if telegram.isGroupOrChannel(chat) {
            showGroupInfo = true
        }
    }

    /// D4：秘密聊天狀態（不是秘密聊天為 nil）
    private var secret: SecretChat? { telegram.secretChat(of: chat.id) }
    private var isSecretChat: Bool { if case .chatTypeSecret? = chat.type { return true } else { return false } }
    /// 秘密聊天還沒準備好（等待對方）或已結束：不能傳訊息
    private var secretBlocked: Bool {
        guard isSecretChat else { return false }
        if case .secretChatStateReady? = secret?.state { return false }
        return true
    }

    /// 點頭像：使用者 → 個人資料；頻道／群組身分發言 → 打開那個聊天
    private func avatarTapped(_ m: Message) {
        switch m.senderId {
        case .messageSenderUser(let s):
            profileUser = ProfileTarget(id: s.userId)
        case .messageSenderChat(let s):
            NotificationCenter.default.post(name: .openChat, object: nil, userInfo: ["chatId": s.chatId])
        }
    }

    // A9／A10：草稿儲存與「正在輸入」節流
    @State private var draftSaveTask: Task<Void, Never>?
    @State private var lastTypingSent = Foundation.Date.distantPast

    /// 表情面板（表情符號／貼圖／GIF）
    @State private var showEmojiPanel = false

    // A15：置頂訊息
    @State private var pinned: Message?
    @State private var pinnedHidden = false

    // A14：聊天內搜尋（⌘F）
    @State private var searching = false
    @State private var searchQuery = ""
    @State private var searchResults: [Message] = []
    @State private var searchIndex = 0
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var searchFocused: Bool

    /// 要捲到並短暫反白的訊息（置頂列、搜尋、全域搜尋結果共用）
    @State private var scrollTarget: Int64?
    @State private var highlighted: Int64?

    init(chat: ChatItem) {
        self.chat = chat
        _unreadAnchor = State(initialValue: chat.unreadCount > 0 ? chat.lastReadInboxMessageId : nil)
    }

    private var items: [Message] { telegram.messages[chat.id] ?? [] }

    /// 這個聊天裡的圖片訊息，給檢視器左右切換用
    private var photoMessages: [Message] {
        items.filter { if case .messagePhoto = $0.content { return true } else { return false } }
    }

    /// 第一則未讀（對方發的、id 大於打開時的已讀位置）
    private var firstUnreadId: Int64? {
        guard let anchor = unreadAnchor else { return nil }
        return items.first { !$0.isOutgoing && $0.id > anchor }?.id
    }

    /// 發送者顯示名稱：自己發的顯示「你」
    private func displayName(of m: Message) -> String {
        m.isOutgoing ? L("你") : telegram.senderAvatar(of: m).title
    }

    /// 這則訊息若是「回覆」，回傳被回覆訊息的摘要（泡泡上方的引用條）
    private func replyInfo(for m: Message) -> ReplyInfo? {
        guard case .messageReplyToMessage(let r)? = m.replyTo else { return nil }
        let chatId = r.chatId == 0 ? chat.id : r.chatId
        let target = telegram.replyTarget(chatId: chatId, messageId: r.messageId)
        let quote = r.quote?.text.text ?? ""
        let text = !quote.isEmpty ? quote
            : target?.content.previewText ?? r.content?.previewText ?? "…"
        var thumb: Minithumbnail?
        switch target?.content ?? r.content {
        case .messagePhoto(let p)?: thumb = p.photo.minithumbnail
        case .messageVideo(let v)?: thumb = v.video.minithumbnail
        case .messageAnimation(let a)?: thumb = a.animation.minithumbnail
        default: thumb = nil
        }
        return ReplyInfo(messageId: r.messageId, name: target.map(displayName) ?? "…", text: text,
                         colorIndex: target.map { telegram.peerColorIndex(of: $0) } ?? 5, thumb: thumb)
    }

    // MARK: 相簿（多張照片一起傳）：同一個 mediaAlbumId 的連續訊息合成一列

    private struct Row {
        let index: Int
        let message: Message
        let album: [Message]
    }

    private static func albumId(_ m: Message) -> Int64 { m.mediaAlbumId.rawValue }

    /// 要顯示的列：相簿只留第一則當代表，其餘併進 album
    private var rows: [Row] {
        var out: [Row] = []
        var i = 0
        while i < items.count {
            let m = items[i]
            var album = [m]
            let aid = Self.albumId(m)
            if aid != 0 {
                var j = i + 1
                while j < items.count, Self.albumId(items[j]) == aid {
                    album.append(items[j])
                    j += 1
                }
            }
            out.append(Row(index: i, message: m, album: album))
            i += album.count
        }
        return out
    }

    /// 相簿裡的某一則 → 該相簿第一則（只有第一則有 .id 可捲到）
    private func rowLeader(_ id: Int64) -> Int64 {
        guard var i = items.firstIndex(where: { $0.id == id }) else { return id }
        let aid = Self.albumId(items[i])
        guard aid != 0 else { return id }
        while i > 0, Self.albumId(items[i - 1]) == aid { i -= 1 }
        return items[i].id
    }

    /// 這則是不是一串的開頭：換人、跨日、未讀線、相隔超過 5 分鐘都算新的一串
    private func isFirstOfRun(_ i: Int) -> Bool {
        guard i > 0 else { return true }
        let m = items[i], prev = items[i - 1]
        if needsDateHeader(i) || m.id == firstUnreadId { return true }
        // 系統訊息自成一行，前後的泡泡各自重新開一串
        if m.content.isService || prev.content.isService { return true }
        if telegram.senderKey(of: prev) != telegram.senderKey(of: m) { return true }
        return m.date - prev.date > 300
    }

    private func isLastOfRun(_ i: Int) -> Bool {
        i + 1 >= items.count || isFirstOfRun(i + 1)
    }

    /// 跟上一則不同天 → 顯示日期分隔線
    private func needsDateHeader(_ i: Int) -> Bool {
        guard i > 0 else { return true }
        return !Calendar.current.isDate(items[i - 1].dateValue, inSameDayAs: items[i].dateValue)
    }

    var body: some View {
        VStack(spacing: 0) {
            if searching { searchBar }
            if let s = secret { SecretChatStatusBar(state: s.state, peerName: chat.title) }
            if let p = pinned, !pinnedHidden, !searching { pinnedBar(p) }
            messageList
            Divider()
            if secretBlocked {
                // D4：等待對方上線或已結束 → 不顯示輸入框
                Text(secret.map { if case .secretChatStateClosed = $0.state { return L("這個秘密聊天已經結束。") } else { return L("等待對方上線…") } } ?? L("等待對方上線…"))
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(14)
            } else if let sel = selectedIds {
                selectionBar(sel)
            } else {
                if let e = editing {
                    editBar(e)
                } else if let f = pendingForward, !f.isEmpty {
                    forwardBar(f)
                } else if let r = replyingTo {
                    replyBar(r)
                }
                if !attachments.isEmpty { attachmentTray }
                if !mentionResults.isEmpty { mentionList }
                composer
            }
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(AccentTheme.current.color, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .background(AccentTheme.current.color.opacity(0.08))
                    .overlay(Label(L("放開以加入附件"), systemImage: "paperclip").font(.title3.bold()))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL, .image], isTargeted: $dropTargeted, perform: handleDrop)
        .overlay {
            if viewingPhoto != nil {
                PhotoViewer(photos: photoMessages, currentId: $viewingPhoto)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: viewingPhoto != nil)
        // Bot 按鈕回覆的提示（例如「已選擇」「你沒有權限」）
        .overlay(alignment: .bottom) { CallbackToast() }
        .animation(.easeOut(duration: 0.2), value: telegram.callbackToast)
        // A4：@提及用 mytg:// 連結，在 App 內打開；其他連結交給系統（瀏覽器、郵件…）
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == RichText.scheme else { return .systemAction }
            let value = url.pathComponents.dropFirst().first ?? ""
            switch url.host {
            case "user": Task { await telegram.openUsername(value) }
            case "uid": if let id = Int64(value) { Task { await telegram.openUser(id) } }
            default: break
            }
            return .handled
        })
        // 視窗標題仍設定（視窗選單、Mission Control 會用到），畫面上改用自訂標題列（H1）
        .navigationTitle(telegram.isSavedMessages(chat.id) ? L("儲存的訊息") : chat.title)
        .toolbar(removing: .title)
        .toolbar {
            // H1／H2：頭像＋名稱＋「8 位成員，2 人在線上」；點一下開聊天資訊（H3）
            ToolbarItem(placement: .navigation) {
                Button(action: openInfo) {
                    HStack(spacing: 10) {
                        if telegram.isSavedMessages(chat.id) {
                            SavedMessagesAvatar(size: 30)
                        } else {
                            Avatar(title: chat.title, id: chat.id, photo: chat.photo?.small,
                                   minithumbnail: chat.photo?.minithumbnail, size: 30)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(telegram.isSavedMessages(chat.id) ? L("儲存的訊息") : chat.title)
                                .font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                                .foregroundStyle(isSecretChat ? AnyShapeStyle(Color.green) : AnyShapeStyle(.primary))
                            let sub = telegram.subtitle(chatId: chat.id)
                            if !sub.isEmpty {
                                Text(sub).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("查看資訊"))
            }
            if isSecretChat {
                // D4：自毀計時、加密金鑰
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker(L("自毀計時"), selection: Binding(
                            get: { chat.autoDeleteTime },
                            set: { v in Task { await telegram.setSelfDestruct(chat.id, seconds: v) } }
                        )) {
                            ForEach(TelegramService.selfDestructOptions, id: \.self) {
                                Text(TelegramService.selfDestructLabel($0)).tag($0)
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label(chat.autoDeleteTime > 0 ? TelegramService.selfDestructLabel(chat.autoDeleteTime) : L("自毀計時"),
                              systemImage: chat.autoDeleteTime > 0 ? "timer.circle.fill" : "timer")
                    }
                    .help(L("自毀計時：對方讀了訊息之後，經過設定的時間自動刪除（雙方都刪）"))
                    .disabled(secretBlocked)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { showKey = true } label: { Image(systemName: "key") }
                        .help(L("加密金鑰"))
                        .disabled(secret == nil || secret?.keyHash.isEmpty == true)
                }
            }
            // H3：搜尋＋更多（取代原本的 ⓘ；資訊改成點標題列或「更多」裡的「查看資訊」）
            ToolbarItem(placement: .primaryAction) {
                Button { toggleSearch() } label: { Image(systemName: "magnifyingglass") }
                    .help(L("在此聊天中搜尋") + "（⌘F）")
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button(L("查看資訊"), systemImage: "info.circle", action: openInfo)
                        .disabled(peerUserId == nil && !telegram.isGroupOrChannel(chat))
                    Button(L("在此聊天中搜尋"), systemImage: "magnifyingglass") { if !searching { toggleSearch() } }
                    Divider()
                    if telegram.isMuted(chat) {
                        Button(L("開啟通知"), systemImage: "bell") { Task { await telegram.setMute(chat.id, seconds: 0) } }
                    } else {
                        Button(L("關閉通知"), systemImage: "bell.slash") {
                            Task { await telegram.setMute(chat.id, seconds: Int(Int32.max)) }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuIndicator(.hidden)
                .help(L("更多"))
            }
        }
        .sheet(isPresented: $showKey) {
            if let s = secret { EncryptionKeyView(keyHash: s.keyHash, peerName: chat.title) }
        }
        .sheet(isPresented: $showGroupInfo) {
            GroupInfoView(chatId: chat.id, onSearch: { if !searching { toggleSearch() } })
        }
        .sheet(item: $profileUser) { target in
            UserProfileView(userId: target.id)
        }
        .confirmationDialog(
            L("刪除訊息？"),
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil; deleteProps = nil } }),
            titleVisibility: .visible
        ) {
            if let m = deleting, let p = deleteProps {
                if p.canBeDeletedForAllUsers {
                    Button(L("為所有人刪除"), role: .destructive) { Task { await telegram.delete(m, revoke: true) } }
                }
                if p.canBeDeletedOnlyForSelf {
                    Button(p.canBeDeletedForAllUsers ? L("只為我刪除") : L("刪除"), role: .destructive) {
                        Task { await telegram.delete(m, revoke: false) }
                    }
                }
            }
            Button(L("取消"), role: .cancel) {}
        }
        .task { await telegram.open(chatId: chat.id) }
        .onAppear {
            if let t = telegram.switchStartedAt[chat.id] {
                perfLog.notice("chat \(chat.id, privacy: .public) view appeared items=\(items.count, privacy: .public) +\(TelegramService.ms(since: t), privacy: .public)ms")
                if !items.isEmpty { telegram.switchStartedAt[chat.id] = nil }
            }
            installPasteMonitor()
            // A9：帶入雲端草稿
            if draft.isEmpty { draft = telegram.chats[chat.id]?.draftText ?? "" }
            telegram.loadMemberCount(chatId: chat.id)
            consumePendingJump()
        }
        .task(id: telegram.pinnedVersion[chat.id] ?? 0) {
            pinned = await telegram.pinnedMessage(chat.id)
        }
        .onChange(of: telegram.pendingJump[chat.id]) { _, _ in consumePendingJump() }
        .background {
            // ⌘F 開關聊天內搜尋（隱藏按鈕承接快捷鍵）
            Button("") { toggleSearch() }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .allowsHitTesting(false)
        }
        .onChange(of: draft) { _, new in
            draftChanged(new)
            updateMentions(new)
        }
        .onChange(of: caret) { _, _ in updateMentions(draft) }
        .onDisappear {
            removePasteMonitor()
            draftSaveTask?.cancel()
            let text = editing == nil ? draft : draftBeforeEdit
            let replyId = replyingTo?.id
            Task {
                await telegram.saveDraft(chatId: chat.id, text: text, replyTo: replyId)
                await telegram.close(chatId: chat.id)
            }
        }
    }

    // MARK: - 訊息列表（A1 載入更早、A7 分隔線與跳到最新）

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: layout == .flat ? 10 : 6) {
                    olderLoader(proxy)
                    ForEach(rows, id: \.message.id) { row in
                        let i = row.index, m = row.message
                        VStack(spacing: 6) {
                            if needsDateHeader(i) { DateSeparator(date: m.dateValue) }
                            if m.id == firstUnreadId { UnreadSeparator() }
                            if m.content.isService {
                                // 系統訊息（建立群組、加人、改名…）：置中灰字
                                ServiceMessageRow(text: telegram.serviceText(m))
                            } else {
                            HStack(spacing: 8) {
                            if let sel = selectedIds {
                                let on = row.album.allSatisfy { sel.contains($0.id) }
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 20))
                                    .foregroundStyle(on ? AnyShapeStyle(AccentTheme.current.color) : AnyShapeStyle(.tertiary))
                                    .padding(.leading, 6)
                            }
                            Bubble(
                                message: m,
                                senderName: telegram.senderAvatar(of: m).title,
                                nameColor: telegram.peerColorIndex(of: m),
                                isGroup: chat.id < 0 || telegram.isSavedMessages(chat.id),
                                status: telegram.outgoingStatus(of: m),
                                firstOfRun: isFirstOfRun(i),
                                lastOfRun: isLastOfRun(i + row.album.count - 1),
                                album: row.album,
                                avatar: telegram.senderAvatar(of: m),
                                reply: replyInfo(for: m),
                                onReply: {
                                    replyingTo = m
                                    composerFocused = true
                                },
                                // X1：跟搜尋、置頂列一樣：沒載入就先載入，捲過去並反白
                                onJumpToReply: { id in jump(to: id) },
                                onOpenPhoto: { viewingPhoto = $0 },
                                onEdit: m.isOutgoing && Self.isText(m) ? { beginEdit(m) } : nil,
                                onDelete: { beginDelete(m) },
                                onSelect: { selectedIds = Set(row.album.map(\.id)) },
                                onAvatarTap: { avatarTapped(m) }
                            )
                            }
                            // 多選中：點整列就是勾選／取消，不觸發連結、圖片
                            .overlay {
                                if selectedIds != nil {
                                    Color.clear.contentShape(Rectangle())
                                        .onTapGesture { toggleSelected(row.album) }
                                }
                            }
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 10)
                                .fill(AccentTheme.current.color.opacity(
                                    highlighted == m.id ? 0.18
                                        : (selectedIds?.contains(m.id) == true ? 0.10 : 0)))
                        )
                        .id(m.id)
                        .onAppear {
                            // 捲到離最新第 500 則以上：背景預抓更早的訊息
                            if readyForOlder, items.count >= 500, i <= items.count - 500 {
                                Task { await telegram.prefetchOlder(chatId: chat.id) }
                            }
                        }
                    }
                    // 底部錨點（捲到底用）
                    Color.clear.frame(height: 1)
                        .id("bottom")
                }
                .padding(12)
            }
            // 一開始就從底部排版，避免延遲排版的估計高度讓最後一則被擠出畫面
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            // 「在底部」用實際捲動位置判斷（離底 120pt 內都算），不靠 1pt 哨兵是否出現
            .onScrollGeometryChange(for: Bool.self) { g in
                g.contentOffset.y + g.containerSize.height >= g.contentSize.height - 120
            } action: { _, near in
                atBottom = near
                // 開始往上看訊息：背景預抓更早的一批
                if !near, readyForOlder { Task { await telegram.prefetchOlder(chatId: chat.id) } }
                // 自己滾回底部：期間進來的新訊息（當時不在底部所以沒標）補標已讀
                if near, readyForOlder { Task { await telegram.markReadIfUnread(chatId: chat.id) } }
            }
            // 從別的 App 切回來、聊天室停在底部：補標已讀
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                if atBottom, readyForOlder { Task { await telegram.markReadIfUnread(chatId: chat.id) } }
            }
            .background { if bgStyle == .none { Color.chatSurface } else { ChatBackgroundView() } }
            .environment(\.chatHasBackground, bgStyle != .none)
            .overlay(alignment: .bottomTrailing) {
                if !atBottom { jumpToLatest(proxy) }
            }
            .onAppear { initialScrollIfNeeded(proxy) }
            .onReceive(NotificationCenter.default.publisher(for: .scrollChatToBottom)) { note in
                guard note.userInfo?["chatId"] as? Int64 == chat.id else { return }
                scrollToBottom(proxy, animated: true)
                Task { await telegram.markRead(chatId: chat.id) }
            }
            .onChange(of: scrollTarget) { _, target in
                guard let target else { return }
                withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(target, anchor: .center) }
                scrollTarget = nil
                // 延遲排版：離得遠時第一次是用估計高度，排好後再校正一次
                Task {
                    try? await Task.sleep(for: .milliseconds(300))
                    proxy.scrollTo(target, anchor: .center)
                }
            }
            .onChange(of: items.last?.id) { _, _ in
                if let t = telegram.switchStartedAt[chat.id], !items.isEmpty {
                    perfLog.notice("chat \(chat.id, privacy: .public) first messages shown items=\(items.count, privacy: .public) +\(TelegramService.ms(since: t), privacy: .public)ms")
                    telegram.switchStartedAt[chat.id] = nil
                }
                if !didInitialScroll {
                    initialScrollIfNeeded(proxy)
                } else if atBottom || items.last?.isOutgoing == true {
                    // 只有在底部、或自己剛發訊息時才自動捲到底；往上看舊訊息時不打擾
                    scrollToBottom(proxy, animated: true)
                    // 新訊息的表情回應／圖片排好後高度會變，再補捲一次
                    Task {
                        try? await Task.sleep(for: .milliseconds(250))
                        if atBottom { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                }
                if atBottom { Task { await telegram.markRead(chatId: chat.id) } }
            }
        }
    }

    /// 最上方：還有更早的訊息就顯示載入列；捲到這裡自動載入
    @ViewBuilder
    private func olderLoader(_ proxy: ScrollViewProxy) -> some View {
        if !items.isEmpty, !telegram.reachedStart.contains(chat.id) {
            Group {
                if telegram.loadingOlder.contains(chat.id) {
                    ProgressView().controlSize(.small)
                } else {
                    Button(L("載入更早的訊息")) { loadOlder(proxy) }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
            }
            .frame(height: 28)
            .onAppear { if readyForOlder { loadOlder(proxy) } }
        }
    }

    private func loadOlder(_ proxy: ScrollViewProxy) {
        let anchor = items.first?.id
        Task {
            await telegram.loadOlder(chatId: chat.id)
            // 舊訊息插在上方後，維持原本看的位置（不要跳）
            if let anchor { proxy.scrollTo(anchor, anchor: .top) }
        }
    }

    /// 第一次有訊息時定位：有未讀就停在「未讀訊息」，否則到底部
    private func initialScrollIfNeeded(_ proxy: ScrollViewProxy) {
        guard !didInitialScroll, !items.isEmpty else { return }
        didInitialScroll = true
        let target = firstUnreadId
        let place = {
            if let target { proxy.scrollTo(target, anchor: .top) } else { proxy.scrollTo("bottom", anchor: .bottom) }
        }
        place()
        Task {
            // 延遲排版的列、表情回應、圖片尺寸會陸續長高；排版穩定前補捲幾次
            for ms in [60, 200, 450] {
                try? await Task.sleep(for: .milliseconds(ms))
                place()
            }
            try? await Task.sleep(for: .milliseconds(100))
            readyForOlder = true
            await telegram.markRead(chatId: chat.id)
        }
    }

    private func jumpToLatest(_ proxy: ScrollViewProxy) -> some View {
        Button {
            scrollToBottom(proxy, animated: true)
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 38, height: 38)
                .background(Circle().fill(.regularMaterial))
                .overlay(Circle().strokeBorder(.separator))
                .overlay(alignment: .top) {
                    if chat.unreadCount > 0 {
                        Text(chat.unreadCount > 99 ? "99+" : "\(chat.unreadCount)")
                            .font(.caption2.bold()).foregroundStyle(.white)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(AccentTheme.current.color))
                            .offset(y: -10)
                    }
                }
        }
        .buttonStyle(.plain)
        .help(L("跳到最新訊息"))
        .padding(16)
        .transition(.opacity)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        if animated {
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
        } else {
            proxy.scrollTo("bottom", anchor: .bottom)
        }
    }

    // MARK: - A5 編輯、刪除

    static func isText(_ m: Message) -> Bool {
        if case .messageText = m.content { return true }
        return false
    }

    private func beginEdit(_ m: Message) {
        guard case .messageText(let t) = m.content else { return }
        Task {
            guard let p = await telegram.properties(of: m), p.canBeEdited else {
                telegram.lastError = L("這則訊息已經不能編輯了")
                return
            }
            if editing == nil { draftBeforeEdit = draft }
            replyingTo = nil
            editing = m
            draft = t.text.text
            composerFocused = true
        }
    }

    private func cancelEdit() {
        editing = nil
        draft = draftBeforeEdit
    }

    private func beginDelete(_ m: Message) {
        Task {
            guard let p = await telegram.properties(of: m),
                  p.canBeDeletedForAllUsers || p.canBeDeletedOnlyForSelf else {
                telegram.lastError = L("這則訊息不能刪除")
                return
            }
            deleteProps = p
            deleting = m
        }
    }

    private func editBar(_ m: Message) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "pencil").foregroundStyle(.tint)
            RoundedRectangle(cornerRadius: 1.5).fill(.tint).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(L("編輯訊息")).font(.caption.bold()).foregroundStyle(.tint)
                Text(m.content.previewText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button(action: cancelEdit) {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(viewingPhoto == nil ? KeyboardShortcut(.escape, modifiers: []) : nil)
            .help(L("取消編輯"))
        }
        .frame(height: 34)
        .padding(.horizontal, 12).padding(.top, 8)
    }

    // MARK: - A9 草稿、A10 正在輸入

    private func draftChanged(_ text: String) {
        guard editing == nil else { return }
        // 告訴對方「正在輸入」：最多每 5 秒送一次。
        // 剛帶入的雲端草稿（內容沒變）不算打字，否則一打開聊天對方就看到「正在輸入」
        let isLoadedDraft = text == (telegram.chats[chat.id]?.draftText ?? "")
        if !text.isEmpty, !isLoadedDraft, Foundation.Date().timeIntervalSince(lastTypingSent) > 5 {
            lastTypingSent = Foundation.Date()
            telegram.sendTyping(chatId: chat.id)
        }
        // 停止打字 1.5 秒後存草稿（雲端同步）
        draftSaveTask?.cancel()
        let replyId = replyingTo?.id
        draftSaveTask = Task {
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            await telegram.saveDraft(chatId: chat.id, text: text, replyTo: replyId)
        }
    }

    // MARK: - 跳到某則訊息（置頂、搜尋共用）

    /// 確保訊息已載入（不在目前範圍就以它為中心載一段），捲過去並反白 1.5 秒
    private func jump(to target: Int64) {
        Task {
            await telegram.ensureLoaded(chatId: chat.id, messageId: target)
            let id = rowLeader(target)
            scrollTarget = id
            highlighted = id
            try? await Task.sleep(for: .milliseconds(1500))
            if highlighted == id { highlighted = nil }
        }
    }

    private func consumePendingJump() {
        guard let id = telegram.pendingJump[chat.id] else { return }
        telegram.pendingJump[chat.id] = nil
        didInitialScroll = true // 不要再被「初次定位到底部」蓋掉
        jump(to: id)
    }

    // MARK: - A15 置頂訊息列

    private func pinnedBar(_ m: Message) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5).fill(.tint).frame(width: 3, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(L("置頂訊息")).font(.caption.bold()).foregroundStyle(.tint)
                Text(m.content.previewText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button { pinnedHidden = true } label: {
                Image(systemName: "xmark").font(.caption).foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(L("隱藏置頂訊息"))
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .contentShape(Rectangle())
        .onTapGesture { jump(to: m.id) }
        .help(L("跳到置頂訊息"))
    }

    // MARK: - A14 聊天內搜尋

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(L("在此聊天中搜尋"), text: $searchQuery)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit { stepSearch(1) }
                .onChange(of: searchQuery) { _, q in runSearch(q) }
            if !searchQuery.isEmpty {
                Text(searchResults.isEmpty ? L("沒有結果") : "\(searchIndex + 1) / \(searchResults.count)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            // 結果是新 → 舊：「上一則」＝更舊
            Button { stepSearch(1) } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.borderless)
                .disabled(searchIndex + 1 >= searchResults.count)
                .help(L("較舊的結果"))
            Button { stepSearch(-1) } label: { Image(systemName: "chevron.down") }
                .buttonStyle(.borderless)
                .disabled(searchIndex == 0)
                .help(L("較新的結果"))
            Button(L("完成")) { toggleSearch() }
                .buttonStyle(.borderless)
                .keyboardShortcut(searching && viewingPhoto == nil ? KeyboardShortcut(.escape, modifiers: []) : nil)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func toggleSearch() {
        searching.toggle()
        if searching {
            searchFocused = true
        } else {
            searchQuery = ""
            searchResults = []
            searchTask?.cancel()
        }
    }

    private func runSearch(_ q: String) {
        searchTask?.cancel()
        searchIndex = 0
        guard !q.trimmingCharacters(in: .whitespaces).isEmpty else {
            searchResults = []
            return
        }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let found = await telegram.searchInChat(chat.id, query: q)
            guard !Task.isCancelled else { return }
            searchResults = found
            if let first = found.first { jump(to: first.id) }
        }
    }

    private func stepSearch(_ delta: Int) {
        let i = searchIndex + delta
        guard searchResults.indices.contains(i) else { return }
        searchIndex = i
        jump(to: searchResults[i].id)
    }

    // MARK: - 回覆列

    private func replyBar(_ r: Message) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrowshape.turn.up.left.fill").foregroundStyle(.tint)
            RoundedRectangle(cornerRadius: 1.5).fill(.tint).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(L("回覆 %@", displayName(of: r))).font(.caption.bold()).foregroundStyle(.tint)
                Text(r.content.previewText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button {
                replyingTo = nil
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            // 圖片檢視器開著時，Esc 留給檢視器關閉用
            .keyboardShortcut(viewingPhoto == nil ? KeyboardShortcut(.escape, modifiers: []) : nil)
            .help(L("取消回覆"))
        }
        .frame(height: 34)
        .padding(.horizontal, 12).padding(.top, 8)
    }

    // MARK: - 附件（A2）

    private var attachmentTray: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(attachments, id: \.self) { url in
                    AttachmentChip(url: url) { attachments.removeAll { $0 == url } }
                }
            }
            .padding(.horizontal, 12).padding(.top, 10)
        }
        .frame(height: 96)
    }

    private var composer: some View {
        HStack(spacing: 12) {
            Button(action: pickFiles) {
                Image(systemName: "paperclip").font(.system(size: 20)).foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(L("附加圖片或檔案"))

            // 超過 8 行就在框內捲動；Shift＋Enter／Option＋Enter 換行，單按 Enter 送出
            ComposerTextView(
                text: $draft, focusRequest: $composerFocused,
                caret: $caret, caretRequest: $caretRequest, fontSize: fontSize,
                onReturn: {
                    if !mentionResults.isEmpty {
                        pickMention(mentionResults[min(mentionIndex, mentionResults.count - 1)])
                    } else {
                        send()
                    }
                },
                onKey: { key in
                    // @提及清單開著時：↑↓ 選、Tab 帶入、Esc 關
                    guard !mentionResults.isEmpty else { return false }
                    switch key {
                    case .up: mentionIndex = max(0, mentionIndex - 1)
                    case .down: mentionIndex = min(mentionResults.count - 1, mentionIndex + 1)
                    case .tab: pickMention(mentionResults[min(mentionIndex, mentionResults.count - 1)])
                    case .escape: mentionResults = []
                    }
                    return true
                }
            )
            .overlay(alignment: .topLeading) {
                if draft.isEmpty {
                    Text(attachments.isEmpty ? L("輸入訊息…") : L("加上說明…"))
                        .font(.system(size: fontSize))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 2)
                        .allowsHitTesting(false)
                }
            }
            .padding(.vertical, 8)
            // 表情面板（送出箭頭左邊）：表情符號插入輸入框；貼圖、GIF 直接送出
            Button { showEmojiPanel.toggle() } label: {
                // C2：官方那種折角方形貼圖圖示
                StickerGlyph().frame(width: 22, height: 22).foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(L("表情符號、貼圖、GIF"))
            .popover(isPresented: $showEmojiPanel, arrowEdge: .top) {
                EmojiPanel(
                    onEmoji: { draft += $0 },
                    onSticker: { s in
                        showEmojiPanel = false
                        lock.noteActivity()
                        let replyId = replyingTo?.id
                        replyingTo = nil
                        Task { await telegram.sendSticker(s, to: chat.id, replyTo: replyId) }
                    },
                    onGif: { a in
                        showEmojiPanel = false
                        lock.noteActivity()
                        let replyId = replyingTo?.id
                        replyingTo = nil
                        Task { await telegram.sendGif(a, to: chat.id, replyTo: replyId) }
                    }
                )
                .environmentObject(telegram)
            }
            Button(action: send) {
                Image(systemName: "paperplane.fill").font(.system(size: 20))
                    .foregroundStyle(canSend ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!canSend)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
    }

    private var canSend: Bool {
        !attachments.isEmpty || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !(pendingForward?.isEmpty ?? true)
    }

    // MARK: - 多選

    private func toggleSelected(_ album: [Message]) {
        guard var sel = selectedIds else { return }
        let ids = album.map(\.id)
        if ids.allSatisfy({ sel.contains($0) }) { ids.forEach { sel.remove($0) } } else { sel.formUnion(ids) }
        selectedIds = sel
    }

    private func selectionBar(_ sel: Set<Int64>) -> some View {
        HStack(spacing: 12) {
            Button(L("取消")) { selectedIds = nil }
                .keyboardShortcut(viewingPhoto == nil ? KeyboardShortcut(.escape, modifiers: []) : nil)
            Spacer()
            Text(L("已選取 %@ 則訊息", "\(sel.count)")).font(.callout).foregroundStyle(.secondary)
            Spacer()
            // 跨訊息拷貝：勾選的訊息依時間順序合成一段文字
            Button {
                copySelected(sel)
            } label: {
                Label(L("拷貝"), systemImage: "doc.on.doc")
            }
            .keyboardShortcut("c", modifiers: .command)
            .disabled(sel.isEmpty)
            Button {
                showSelectionForward = true
            } label: {
                Label(L("轉傳"), systemImage: "arrowshape.turn.up.right")
            }
            .buttonStyle(.borderedProminent)
            .disabled(sel.isEmpty)
            .popover(isPresented: $showSelectionForward, arrowEdge: .top) {
                ForwardChatList(
                    onPick: { id in
                        let ms = items.filter { sel.contains($0.id) }
                        showSelectionForward = false
                        selectedIds = nil
                        telegram.startForward(ms, to: id)
                    },
                    onBack: { showSelectionForward = false }
                )
                .frame(width: 320, height: 420)
                .environmentObject(telegram)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
    }

    /// 多選拷貝：同一人發的只放文字（一則一行）；有不同人時，換人就加一行「名字：」
    private func copySelected(_ sel: Set<Int64>) {
        let ms = items.filter { sel.contains($0.id) }.sorted { $0.id < $1.id }
        let multipleSenders = Set(ms.map { telegram.senderKey(of: $0) }).count > 1
        var lines: [String] = []
        var lastSender: Int64?
        for m in ms {
            let text = Self.plainText(of: m)
            guard !text.isEmpty else { continue }
            if multipleSenders {
                let key = telegram.senderKey(of: m)
                if key != lastSender {
                    if !lines.isEmpty { lines.append("") }
                    lines.append(displayName(of: m) + "：")
                    lastSender = key
                }
            }
            lines.append(text)
        }
        guard !lines.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        selectedIds = nil
        telegram.showToast(L("已拷貝 %@ 則訊息", "\(ms.count)"))
    }

    /// 可拷貝的文字：文字訊息、媒體說明；其他類型用預覽文字（例如「🖼 圖片」）
    static func plainText(of m: Message) -> String {
        switch m.content {
        case .messageText(let t): return t.text.text
        case .messagePhoto(let p) where !p.caption.text.isEmpty: return p.caption.text
        case .messageVideo(let v) where !v.caption.text.isEmpty: return v.caption.text
        case .messageAnimation(let a) where !a.caption.text.isEmpty: return a.caption.text
        case .messageDocument(let d) where !d.caption.text.isEmpty: return d.caption.text
        default: return m.content.previewText
        }
    }

    // MARK: - 轉傳列

    private var pendingForward: [Message]? { telegram.pendingForward[chat.id] }

    private func forwardBar(_ ms: [Message]) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrowshape.turn.up.right.fill").foregroundStyle(.tint)
            RoundedRectangle(cornerRadius: 1.5).fill(.tint).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(L("轉傳 %@ 則訊息", "\(ms.count)")).font(.caption.bold()).foregroundStyle(.tint)
                if let m = ms.first {
                    Text("\(displayName(of: m))：\(m.content.previewText)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Button {
                telegram.pendingForward[chat.id] = nil
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(viewingPhoto == nil && mentionResults.isEmpty ? KeyboardShortcut(.escape, modifiers: []) : nil)
            .help(L("取消轉傳"))
        }
        .frame(height: 34)
        .padding(.horizontal, 12).padding(.top, 8)
        .onAppear { composerFocused = true }
    }

    // MARK: - @提及

    /// 只有群組（不含頻道）能 @ 成員
    private var canMention: Bool {
        switch chat.type {
        case .chatTypeBasicGroup?: return true
        case .chatTypeSupergroup(let g)?: return !g.isChannel
        default: return false
        }
    }

    /// 游標前面是「@字」（@ 前面是開頭或空白）→ 回傳 @ 的位置和後面的字；caret 是 UTF-16 位移
    static func mentionQuery(in text: String, caret: Int) -> (at: String.Index, query: String)? {
        let u16 = text.utf16
        let off = min(max(caret, 0), u16.count)
        guard let end = u16.index(u16.startIndex, offsetBy: off).samePosition(in: text) else { return nil }
        let before = text[..<end]
        guard let at = before.lastIndex(of: "@") else { return nil }
        if at != text.startIndex, !text[text.index(before: at)].isWhitespace { return nil }
        let q = before[before.index(after: at)...]
        guard q.count <= 32, !q.contains(where: { $0.isWhitespace }) else { return nil }
        return (at, String(q))
    }

    private func updateMentions(_ text: String) {
        mentionTask?.cancel()
        if text.isEmpty { nameMentions = [] }
        guard canMention, editing == nil, let q = Self.mentionQuery(in: text, caret: caret)?.query else {
            mentionResults = []
            return
        }
        mentionTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let found = await telegram.mentionCandidates(chatId: chat.id, query: q)
            guard !Task.isCancelled else { return }
            mentionResults = found
            mentionIndex = 0
        }
    }

    private static func fullName(_ u: User) -> String {
        [u.firstName, u.lastName].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// 帶入：有 username 用 @username；沒有就放名字，送出時標成提及連結
    private func pickMention(_ u: User) {
        guard let m = Self.mentionQuery(in: draft, caret: caret) else { return }
        let head = String(draft[..<m.at])
        // 只換掉「@字」，游標後面原本的內容留著
        let tailStart = draft.index(m.at, offsetBy: m.query.count + 1)
        var tail = String(draft[tailStart...])
        if tail.first == " " { tail.removeFirst() }
        let insert: String
        if let un = u.usernames?.activeUsernames.first {
            insert = "@\(un) "
        } else {
            let name = Self.fullName(u)
            insert = name + " "
            nameMentions.append(NameMention(name: name, userId: u.id))
        }
        caretRequest = (head + insert).utf16.count
        draft = head + insert + tail
        mentionTask?.cancel()
        mentionResults = []
        composerFocused = true
    }

    /// 送出前把選過的名字轉成 mentionName 標記（UTF-16 位置）
    private func mentionEntities(in text: String) -> [TextEntity] {
        var used: [Range<String.Index>] = []
        var out: [TextEntity] = []
        for m in nameMentions where !m.name.isEmpty {
            var from = text.startIndex
            while let r = text.range(of: m.name, range: from..<text.endIndex) {
                if !used.contains(where: { $0.overlaps(r) }) {
                    used.append(r)
                    out.append(TextEntity(
                        length: m.name.utf16.count,
                        offset: text.utf16.distance(from: text.startIndex, to: r.lowerBound),
                        type: .textEntityTypeMentionName(TextEntityTypeMentionName(userId: m.userId))
                    ))
                    break
                }
                from = r.upperBound
            }
        }
        return out.sorted { $0.offset < $1.offset }
    }

    private var mentionList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(mentionResults.enumerated()), id: \.element.id) { i, u in
                        // 選中那列：實心主題色＋白字（跟官方一樣），其他列維持淡色
                        let picked = i == mentionIndex
                        Button { pickMention(u) } label: {
                            HStack(spacing: 10) {
                                Avatar(title: Self.fullName(u), id: u.id, photo: u.profilePhoto?.small,
                                       minithumbnail: u.profilePhoto?.minithumbnail, size: 28)
                                Text(Self.fullName(u)).lineLimit(1)
                                    .foregroundStyle(picked ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
                                if let un = u.usernames?.activeUsernames.first {
                                    Text("@" + un).lineLimit(1)
                                        .foregroundStyle(picked ? AnyShapeStyle(Color.white.opacity(0.8)) : AnyShapeStyle(.secondary))
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 14).padding(.vertical, 5)
                            .background(picked ? AccentTheme.current.color : .clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(u.id)
                    }
                }
            }
            .frame(height: min(CGFloat(mentionResults.count) * 38, 228))
            .onChange(of: mentionIndex) { _, i in
                if mentionResults.indices.contains(i) { proxy.scrollTo(mentionResults[i].id) }
            }
        }
        .overlay(alignment: .top) { Divider() }
    }

    private func send() {
        if let e = editing {
            let text = draft
            draft = draftBeforeEdit
            editing = nil
            Task { await telegram.edit(e, text: text) }
            return
        }
        guard canSend else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let entities = mentionEntities(in: text)
        let files = attachments
        let replyId = replyingTo?.id
        let forwards = pendingForward ?? []
        draft = ""
        attachments = []
        replyingTo = nil
        nameMentions = []
        mentionResults = []
        telegram.pendingForward[chat.id] = nil
        lock.noteActivity() // 有傳出訊息 → 自動上鎖重新計時
        Task {
            // 先送附註文字，再送轉傳的訊息（跟官方一樣）
            if files.isEmpty {
                await telegram.send(text: text, to: chat.id, replyTo: replyId, entities: entities)
            } else {
                await telegram.sendFiles(files, caption: text, to: chat.id, replyTo: replyId)
            }
            if !forwards.isEmpty { await telegram.forward(forwards, to: chat.id) }
        }
    }

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.message = L("選擇要傳送的圖片或檔案")
        if panel.runModal() == .OK { addAttachments(panel.urls) }
    }

    private func addAttachments(_ urls: [URL]) {
        for u in urls where !attachments.contains(u) { attachments.append(u) }
        composerFocused = true
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { addAttachments([url]) } }
                }
            } else if p.canLoadObject(ofClass: NSImage.self) {
                // 從瀏覽器等拖進來的圖片（沒有檔案）→ 存成暫存 PNG
                _ = p.loadObject(ofClass: NSImage.self) { obj, _ in
                    guard let img = obj as? NSImage else { return }
                    DispatchQueue.main.async {
                        if let url = TelegramService.writePastedImage(img) { addAttachments([url]) }
                    }
                }
            }
        }
        return true
    }

    /// ⌘V：剪貼簿是檔案或圖片（截圖）時加成附件；是文字就照常貼進輸入框
    private func installPasteMonitor() {
        guard pasteMonitor == nil else { return }
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers == "v",
                  viewingPhoto == nil, !lock.isLocked else { return event }
            let pb = NSPasteboard.general
            if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
               !urls.isEmpty {
                addAttachments(urls)
                return nil
            }
            if pb.string(forType: .string) == nil,
               let img = NSImage(pasteboard: pb),
               let url = TelegramService.writePastedImage(img) {
                addAttachments([url])
                return nil
            }
            // 文字裡的網址有 %E8%B3%87… 這種編碼：還原成可讀文字再貼（剪貼簿本身不改）
            if let text = pb.string(forType: .string),
               case let decoded = URLDecoding.decodeURLs(in: text), decoded != text,
               let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.isEditable {
                tv.insertText(decoded, replacementRange: tv.selectedRange())
                return nil
            }
            return event
        }
    }

    private func removePasteMonitor() {
        if let m = pasteMonitor { NSEvent.removeMonitor(m) }
        pasteMonitor = nil
    }
}

/// 系統訊息（建立群組、加人、改名…）：置中灰字，有聊天背景時用半透明膠囊
private struct ServiceMessageRow: View {
    let text: String
    @AppStorage(UIScale.key) private var ui = UIScale.default
    @Environment(\.chatHasBackground) private var hasBackground

    var body: some View {
        Text(text)
            .font(.system(size: 12.5 * ui, weight: .medium))
            .multilineTextAlignment(.center)
            .foregroundStyle(hasBackground ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background {
                if hasBackground { Capsule().fill(.black.opacity(0.25)) }
            }
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 2)
            .textSelection(.enabled)
    }
}

/// 日期分隔線：今天／昨天／日期
private struct DateSeparator: View {
    let date: Foundation.Date
    @AppStorage(UIScale.key) private var ui = UIScale.default
    @Environment(\.chatHasBackground) private var hasBackground
    @AppStorage(MessageLayoutStyle.key) private var layout = MessageLayoutStyle.flat
    /// S2：扁平且沒背景時，不要灰膠囊，改成較大的灰字
    private var plain: Bool { layout == .flat && !hasBackground }

    var body: some View {
        Group {
            if Calendar.current.isDateInToday(date) {
                Text(L("今天"))
            } else if Calendar.current.isDateInYesterday(date) {
                Text(L("昨天"))
            } else if Calendar.current.isDate(date, equalTo: .now, toGranularity: .year) {
                Text(date, format: .dateTime.month().day().weekday(.abbreviated))
            } else {
                Text(date, format: .dateTime.year().month().day())
            }
        }
        .font(.system(size: (plain ? 13 : 11) * ui, weight: plain ? .medium : .semibold))
        .foregroundStyle(hasBackground ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
        .padding(.horizontal, 10).padding(.vertical, plain ? 6 : 3)
        .background(Capsule().fill(hasBackground ? AnyShapeStyle(.black.opacity(0.3))
                                   : plain ? AnyShapeStyle(Color.clear) : AnyShapeStyle(.quaternary)))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }
}

/// 「未讀訊息」分隔線
private struct UnreadSeparator: View {
    @Environment(\.chatHasBackground) private var hasBackground

    var body: some View {
        // S1：跟官方一樣的全寬淡灰橫條，置中「未讀訊息」
        HStack {
            Spacer()
            Text(L("未讀訊息")).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.vertical, 5)
        .background(hasBackground ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(Color.primary.opacity(0.05)))
        .padding(.horizontal, -12) // 抵銷列表左右內距，畫滿整個寬度
        .padding(.vertical, 6)
    }
}

/// 待送出的附件縮圖：圖片顯示縮圖，其他顯示檔案圖示；右上角 × 移除
private struct AttachmentChip: View {
    let url: URL
    let onRemove: () -> Void

    private var isImage: Bool {
        UTType(filenameExtension: url.pathExtension.lowercased())?.conforms(to: .image) ?? false
    }

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if isImage, let img = NSImage(contentsOf: url) {
                    Image(nsImage: img).resizable().scaledToFill()
                } else {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().scaledToFit().padding(8)
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .topTrailing) {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.6))
                }
                .buttonStyle(.plain)
                .offset(x: 6, y: -6)
            }
            Text(url.lastPathComponent).font(.caption2).lineLimit(1).frame(width: 72)
        }
    }
}

private struct Bubble: View {
    @EnvironmentObject private var telegram: TelegramService
    let message: Message
    /// 傳送者顯示名稱（扁平模式每串第一則都顯示；泡泡模式只在群組顯示）
    let senderName: String
    /// M3：傳送者的對象色編號（名稱、頭像）
    let nameColor: Int
    /// 泡泡模式是否顯示名稱（群組裡別人的訊息）
    let isGroup: Bool
    /// 自己發出的訊息才有（✓ / ✓✓ / 傳送中 / 失敗）
    let status: OutgoingStatus?
    /// 這一串的第一則（扁平：顯示頭像＋名字；泡泡：顯示名字）
    let firstOfRun: Bool
    /// 這一串的最後一則（泡泡：頭像放在最後一則旁邊）
    let lastOfRun: Bool
    /// 相簿（多張照片一起傳）：包含自己在內的整組訊息；一般訊息只有自己
    let album: [Message]
    let avatar: (id: Int64, title: String, photo: File?)
    /// 這則是回覆時，被回覆訊息的摘要
    let reply: ReplyInfo?
    let onReply: () -> Void
    let onJumpToReply: (Int64) -> Void
    /// 點照片：開檢視器（帶照片那則的 id）
    let onOpenPhoto: (Int64) -> Void
    /// 自己的文字訊息才有
    let onEdit: (() -> Void)?
    let onDelete: () -> Void
    let onSelect: () -> Void
    /// 點頭像（開個人資料）
    let onAvatarTap: () -> Void

    @AppStorage(ChatFontSize.key) private var fontSize = ChatFontSize.default
    @AppStorage(UIScale.key) private var ui = UIScale.default
    @AppStorage(MessageLayoutStyle.key) private var layout = MessageLayoutStyle.flat
    @Environment(\.colorScheme) private var scheme
    /// 右鍵選單（表情列＋功能）是否開著
    @State private var showMenu = false
    /// 右鍵當下這則訊息裡選取的文字
    @State private var selectedText: String?

    private var flat: Bool { layout == .flat }
    private var isAlbum: Bool { album.count > 1 }

    /// 相簿的說明：哪一則有寫就用哪一則
    private var albumCaption: FormattedText {
        for m in album {
            switch m.content {
            case .messagePhoto(let p) where !p.caption.text.isEmpty: return p.caption
            case .messageVideo(let v) where !v.caption.text.isEmpty: return v.caption
            case .messageAnimation(let a) where !a.caption.text.isEmpty: return a.caption
            case .messageDocument(let d) where !d.caption.text.isEmpty: return d.caption
            case .messageAudio(let a) where !a.caption.text.isEmpty: return a.caption
            default: continue
            }
        }
        return FormattedText(entities: [], text: "")
    }

    /// 相簿的媒體：依序排在一起
    private func albumMedia(maxWidth: CGFloat, maxHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(album, id: \.id) { m in
                switch m.content {
                case .messagePhoto(let p):
                    PhotoView(photo: p.photo, maxWidth: maxWidth, maxHeight: maxHeight, onOpen: { onOpenPhoto(m.id) })
                case .messageVideo(let v):
                    VideoThumbView(kind: .video(duration: v.video.duration),
                                   thumbnail: v.video.thumbnail, minithumbnail: v.video.minithumbnail,
                                   file: v.video.video, width: v.video.width, height: v.video.height)
                case .messageAnimation(let a):
                    VideoThumbView(kind: .gif,
                                   thumbnail: a.animation.thumbnail, minithumbnail: a.animation.minithumbnail,
                                   file: a.animation.animation, width: a.animation.width, height: a.animation.height,
                                   mimeType: a.animation.mimeType)
                case .messageDocument(let d):
                    FileRow(file: d.document.document, name: d.document.fileName, icon: nil,
                            mimeType: d.document.mimeType, outgoing: onAccent)
                        .frame(maxWidth: maxWidth, alignment: .leading)
                case .messageAudio(let a):
                    FileRow(file: a.audio.audio, name: a.audio.fileName, icon: "music.note",
                            mimeType: a.audio.mimeType, outgoing: onAccent)
                        .frame(maxWidth: maxWidth, alignment: .leading)
                default:
                    EmptyView()
                }
            }
        }
    }
    /// 儲存的訊息裡轉傳進來的：顯示成原作者發的（左側、不用主題色泡泡、不再標「轉傳自」）
    private var asOriginal: Bool { telegram.savedOrigin(of: message) != nil }
    private var outgoing: Bool { message.isOutgoing && !asOriginal }
    /// 文字是否畫在主題色泡泡上（白字）：只有泡泡模式的自己訊息
    private var onAccent: Bool { outgoing && !flat }
    private var nameStyle: Color { PeerColor.name(nameColor, dark: scheme == .dark) }
    /// T3：扁平 36pt；泡泡 32pt
    private var avatarSize: CGFloat { flat ? 36 : 32 }

    var body: some View {
        if flat { flatRow } else { bubbleRow }
    }

    // MARK: - 扁平（M1、M2、M4、T3）

    private var flatRow: some View {
        HStack(alignment: .top, spacing: 12) {
            // M2：頭像放在一串的第一則，與名字同高
            Group {
                if firstOfRun {
                    avatarView
                } else {
                    Color.clear.frame(width: avatarSize, height: 1)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                if firstOfRun {
                    Text(senderName).font(.system(size: 13.5 * ui, weight: .semibold))
                        .foregroundStyle(nameStyle).lineLimit(1)
                }
                replyHeader
                flatContent
                InlineKeyboard(message: message, maxWidth: 480)
                ReactionChips(message: message, onAccent: false)
            }
            .frame(maxWidth: 640, alignment: .leading)
            .overlay(RightClickCatcher { openMenu() })
            .popover(isPresented: $showMenu, arrowEdge: .trailing) { menu }
            Spacer(minLength: 8)
            // M4：時間在右上（第一則與名字同一行）
            metaRow(onAccent: false)
                .padding(.top, firstOfRun ? 2 : 1)
        }
        .padding(.top, firstOfRun ? 10 : 0)
    }

    @ViewBuilder
    private var flatContent: some View {
        if isAlbum {
            media(caption: albumCaption) { albumMedia(maxWidth: 360, maxHeight: 400) }
        } else {
            flatSingle
        }
    }

    @ViewBuilder
    private var flatSingle: some View {
        switch message.content {
        case .messagePhoto(let p):
            media(caption: p.caption) {
                PhotoView(photo: p.photo, maxWidth: 360, maxHeight: 400, onOpen: { onOpenPhoto(message.id) })
            }
        case .messageVideo(let v):
            media(caption: v.caption) {
                VideoThumbView(kind: .video(duration: v.video.duration),
                               thumbnail: v.video.thumbnail, minithumbnail: v.video.minithumbnail,
                               file: v.video.video, width: v.video.width, height: v.video.height)
            }
        case .messageAnimation(let a):
            media(caption: a.caption) {
                VideoThumbView(kind: .gif,
                               thumbnail: a.animation.thumbnail, minithumbnail: a.animation.minithumbnail,
                               file: a.animation.animation, width: a.animation.width, height: a.animation.height,
                               mimeType: a.animation.mimeType)
            }
        case .messageVideoNote(let n):
            VideoThumbView(kind: .round(duration: n.videoNote.duration),
                           thumbnail: n.videoNote.thumbnail, minithumbnail: n.videoNote.minithumbnail,
                           file: n.videoNote.video, width: n.videoNote.length, height: n.videoNote.length)
        case .messageDocument(let d):
            media(caption: d.caption) {
                FileRow(file: d.document.document, name: d.document.fileName, icon: nil,
                        mimeType: d.document.mimeType, outgoing: false)
                    .frame(maxWidth: 360, alignment: .leading)
            }
        case .messageAudio(let a):
            media(caption: a.caption) {
                FileRow(file: a.audio.audio,
                        name: [a.audio.performer, a.audio.title].filter { !$0.isEmpty }.joined(separator: " – ")
                            .nonEmpty ?? a.audio.fileName,
                        icon: "music.note", mimeType: a.audio.mimeType, outgoing: false)
                    .frame(maxWidth: 360, alignment: .leading)
            }
        case .messageVoiceNote(let v):
            media(caption: v.caption) {
                VoiceNoteView(message: message, note: v.voiceNote, isListened: v.isListened, outgoing: false)
            }
        case .messageSticker(let s):
            StickerView(sticker: s.sticker)
        case .messageAnimatedEmoji(let e):
            // 單一 emoji：有動畫就播（跟手機一樣大、不加泡泡），沒有就放大字
            if let s = e.animatedEmoji.sticker {
                StickerView(sticker: s, maxSide: 120)
            } else {
                Text(e.emoji).font(.system(size: 64))
            }
        default:
            VStack(alignment: .leading, spacing: 6) {
                if let preview = linkPreview, preview.showAboveText { LinkPreviewCard(preview: preview, outgoing: false) }
                bodyTextView
                if let preview = linkPreview, !preview.showAboveText { LinkPreviewCard(preview: preview, outgoing: false) }
            }
        }
    }

    /// 媒體＋說明（扁平模式）
    private func media<Media: View>(caption: FormattedText, @ViewBuilder content: () -> Media) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            content()
            if !caption.text.isEmpty {
                captionText(caption)
            }
        }
    }

    // MARK: - 泡泡（原本的樣子，加上 M2、M3、M5、P2、P3、R2 的修正）

    private var bubbleRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if outgoing {
                Spacer(minLength: 80)
            } else if lastOfRun {
                avatarView
            } else {
                // 沒頭像的訊息也保留位置，讓同一人的泡泡左緣對齊
                Color.clear.frame(width: avatarSize, height: 1)
            }
            VStack(alignment: outgoing ? .trailing : .leading, spacing: 4) {
                bubble
                    // 右鍵：跳出仿官方的選單（上方表情列＋功能清單）
                    .overlay(RightClickCatcher { openMenu() })
                    .popover(isPresented: $showMenu, arrowEdge: outgoing ? .leading : .trailing) { menu }
                // 貼圖、圓形影片沒有泡泡：表情回應放下面
                if !hasBubble { ReactionChips(message: message, onAccent: false) }
                // Bot 決策卡等的選項按鈕：畫在泡泡正下方
                InlineKeyboard(message: message, maxWidth: 420)
            }
            if !outgoing { Spacer(minLength: 80) }
        }
    }

    /// 右鍵：先記下這則訊息裡選取的文字（選了整則就當沒選），再開選單
    private func openMenu() {
        selectedText = SelectionGrabber.current().flatMap { sel in
            guard SelectionGrabber.belongs(sel, to: copyText),
                  sel.filter({ !$0.isWhitespace }) != copyText.filter({ !$0.isWhitespace }) else { return nil }
            return sel
        }
        showMenu = true
    }

    private var menu: some View {
        MessageMenu(
            message: message, copyText: copyText, selectedText: selectedText,
            onReply: onReply, onEdit: onEdit, onDelete: onDelete, onSelect: onSelect,
            dismiss: { showMenu = false }
        )
    }

    private var avatarView: some View {
        Avatar(title: avatar.title, id: avatar.id, photo: avatar.photo, size: avatarSize)
            .contentShape(Circle())
            .onTapGesture(perform: onAvatarTap)
            .help(L("查看資訊"))
    }

    private var hasBubble: Bool {
        switch message.content {
        case .messageSticker, .messageVideoNote, .messageAnimatedEmoji: return false
        default: return true
        }
    }

    /// 泡泡內文：文字訊息套用格式（連結可點、粗體…），其他類型用預覽文字
    private var bodyText: AttributedString {
        if case .messageText(let t) = message.content {
            return RichText.attributed(t.text, outgoing: onAccent)
        }
        return AttributedString(message.content.previewText)
    }

    /// T1：內文行距加大
    private var bodyTextView: some View {
        Text(bodyText)
            .font(.system(size: fontSize))
            .lineSpacing(3)
            .textSelection(.enabled)
            .multilineTextAlignment(.leading)
    }

    private func captionText(_ caption: FormattedText) -> some View {
        Text(RichText.attributed(caption, outgoing: onAccent))
            .font(.system(size: fontSize))
            .lineSpacing(3)
            .textSelection(.enabled)
            .multilineTextAlignment(.leading)
    }

    /// A11：文字訊息附帶的連結預覽（不支援的類型不顯示）
    private var linkPreview: LinkPreview? {
        guard case .messageText(let t) = message.content, let p = t.linkPreview else { return nil }
        if case .linkPreviewTypeUnsupported = p.type, p.title.isEmpty, p.description.text.isEmpty { return nil }
        return p
    }

    /// 可複製的文字：一般訊息的內容或圖片／影片的說明
    private var copyText: String {
        switch message.content {
        case .messageText(let t): return t.text.text
        case .messagePhoto(let p): return p.caption.text
        case .messageVideo(let v): return v.caption.text
        case .messageAnimation(let a): return a.caption.text
        case .messageDocument(let d): return d.caption.text
        default: return ""
        }
    }

    /// 轉傳來源：名字（使用者、群組、頻道；隱藏帳號用對方設定的名字）
    private var forwardOrigin: (name: String, avatarId: Int64, photo: ChatPhotoInfo?, userPhoto: ProfilePhoto?, open: (() -> Void)?)? {
        guard let info = message.forwardInfo else { return nil }
        switch info.origin {
        case .messageOriginUser(let o):
            let u = telegram.users[o.senderUserId]
            if u == nil { Task { await telegram.loadUser(o.senderUserId) } }
            let name = u.map { [$0.firstName, $0.lastName].filter { !$0.isEmpty }.joined(separator: " ") } ?? "…"
            return (name, o.senderUserId, nil, u?.profilePhoto, { Task { await telegram.openUser(o.senderUserId) } })
        case .messageOriginHiddenUser(let o):
            return (o.senderName, Int64(o.senderName.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }), nil, nil, nil)
        case .messageOriginChat(let o):
            if telegram.chats[o.senderChatId] == nil { Task { await telegram.loadChat(o.senderChatId) } }
            let title = telegram.chats[o.senderChatId]?.title ?? "…"
            let name = o.authorSignature.isEmpty ? title : "\(title)（\(o.authorSignature)）"
            return (name, o.senderChatId, telegram.chats[o.senderChatId]?.photo, nil, {
                NotificationCenter.default.post(name: .openChat, object: nil, userInfo: ["chatId": o.senderChatId])
            })
        case .messageOriginChannel(let o):
            if telegram.chats[o.chatId] == nil { Task { await telegram.loadChat(o.chatId) } }
            let title = telegram.chats[o.chatId]?.title ?? "…"
            let name = o.authorSignature.isEmpty ? title : "\(title)（\(o.authorSignature)）"
            return (name, o.chatId, telegram.chats[o.chatId]?.photo, nil, {
                NotificationCenter.default.post(name: .openChat, object: nil,
                                                userInfo: ["chatId": o.chatId, "messageId": o.messageId])
            })
        }
    }

    /// 「轉傳自 某某」：放在引用條上面；點名字打開來源
    @ViewBuilder
    private var forwardHeader: some View {
        if !asOriginal, let o = forwardOrigin {
            let style: AnyShapeStyle = onAccent ? AnyShapeStyle(Color.white.opacity(0.9)) : AnyShapeStyle(AccentTheme.current.color)
            HStack(spacing: 4) {
                Image(systemName: "arrowshape.turn.up.right.fill").font(.system(size: 10))
                Text(L("轉傳自")).font(.system(size: 12))
                Avatar(title: o.name, id: o.avatarId,
                       photo: o.userPhoto?.small ?? o.photo?.small,
                       minithumbnail: o.userPhoto?.minithumbnail ?? o.photo?.minithumbnail, size: 16)
                    .padding(.horizontal, 1)
                Text(o.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(style)
            .contentShape(Rectangle())
            .onTapGesture { o.open?() }
            .help(o.open == nil ? "" : L("打開來源"))
        }
    }

    /// M5：引用條用被引用者的顏色；被引用的是照片／影片時顯示小縮圖；點一下跳到原訊息（X1）
    @ViewBuilder
    private var replyHeader: some View {
        forwardHeader
        if let reply {
            let color = PeerColor.name(reply.colorIndex, dark: scheme == .dark)
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(onAccent ? Color.white : color)
                    .frame(width: 3)
                if let t = reply.thumb, let img = ImageCache.image(minithumbnail: t) {
                    Image(nsImage: img).resizable().scaledToFill()
                        .frame(width: 32, height: 32)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(reply.name).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(onAccent ? Color.white : color)
                    Text(reply.text).font(.system(size: 12)).lineLimit(1)
                        .foregroundStyle(onAccent ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.primary))
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4).padding(.leading, 6).padding(.trailing, 10)
            .frame(maxWidth: flat ? 600 : 300, alignment: .leading)
            .fixedSize(horizontal: !flat, vertical: true)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(onAccent ? Color.white.opacity(0.18) : color.opacity(0.1))
            )
            .contentShape(Rectangle())
            .onTapGesture { onJumpToReply(reply.messageId) }
            .help(L("跳到原訊息"))
        }
    }

    @ViewBuilder
    private var bubble: some View {
        if isAlbum {
            mediaBubble(caption: albumCaption, width: 320) { albumMedia(maxWidth: 320, maxHeight: 360) }
        } else {
            bubbleSingle
        }
    }

    @ViewBuilder
    private var bubbleSingle: some View {
        switch message.content {
        case .messagePhoto(let p):
            // P2／P3：照片完整顯示不裁切；說明文字寬度跟照片一樣，左右留白對稱
            mediaBubble(caption: p.caption, width: PhotoView.displaySize(of: p.photo, maxWidth: 320, maxHeight: 360).width) {
                PhotoView(photo: p.photo, onOpen: { onOpenPhoto(message.id) })
            }
        case .messageVideo(let v):
            mediaBubble(caption: v.caption, width: nil) {
                VideoThumbView(kind: .video(duration: v.video.duration),
                               thumbnail: v.video.thumbnail, minithumbnail: v.video.minithumbnail,
                               file: v.video.video, width: v.video.width, height: v.video.height)
            }
        case .messageAnimation(let a):
            mediaBubble(caption: a.caption, width: nil) {
                VideoThumbView(kind: .gif,
                               thumbnail: a.animation.thumbnail, minithumbnail: a.animation.minithumbnail,
                               file: a.animation.animation, width: a.animation.width, height: a.animation.height,
                               mimeType: a.animation.mimeType)
            }
        case .messageVideoNote(let n):
            // 圓形影片：跟貼圖一樣不加泡泡底色
            VStack(alignment: outgoing ? .trailing : .leading, spacing: 4) {
                VideoThumbView(kind: .round(duration: n.videoNote.duration),
                               thumbnail: n.videoNote.thumbnail, minithumbnail: n.videoNote.minithumbnail,
                               file: n.videoNote.video, width: n.videoNote.length, height: n.videoNote.length)
                floatingMeta
            }
        case .messageDocument(let d):
            fileBubble(caption: d.caption) {
                FileRow(file: d.document.document, name: d.document.fileName, icon: nil,
                        mimeType: d.document.mimeType, outgoing: outgoing)
            }
        case .messageAudio(let a):
            fileBubble(caption: a.caption) {
                FileRow(file: a.audio.audio,
                        name: [a.audio.performer, a.audio.title].filter { !$0.isEmpty }.joined(separator: " – ")
                            .nonEmpty ?? a.audio.fileName,
                        icon: "music.note", mimeType: a.audio.mimeType, outgoing: outgoing)
            }
        case .messageVoiceNote(let v):
            // A12：語音訊息在 App 內播放
            fileBubble(caption: v.caption) {
                VoiceNoteView(message: message, note: v.voiceNote, isListened: v.isListened, outgoing: outgoing)
            }
        case .messageSticker(let s):
            // 貼圖：官方 App 也不加泡泡底色
            VStack(alignment: outgoing ? .trailing : .leading, spacing: 4) {
                senderLabel
                StickerView(sticker: s.sticker)
                floatingMeta
            }
        case .messageAnimatedEmoji(let e):
            // 單一 emoji：有動畫就播，跟貼圖一樣不加泡泡
            VStack(alignment: outgoing ? .trailing : .leading, spacing: 4) {
                senderLabel
                if let s = e.animatedEmoji.sticker {
                    StickerView(sticker: s, maxSide: 120)
                } else {
                    Text(e.emoji).font(.system(size: 64))
                }
                floatingMeta
            }
        default:
            textBubble
        }
    }

    /// 圖片／影片／GIF：媒體在上、說明文字＋時間在下；R2：表情回應放在泡泡裡
    private func mediaBubble<Media: View>(caption: FormattedText, width: CGFloat?,
                                          @ViewBuilder media: () -> Media) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            senderLabel.padding(.horizontal, 6).padding(.top, 2)
            replyHeader
            media()
            BubbleContentLayout(maxWidth: max((width ?? 320) - 12, 120)) {
                if !caption.text.isEmpty { captionText(caption) }
                meta
            }
            .padding(.horizontal, 6)
            ReactionChips(message: message, onAccent: onAccent).padding(.horizontal, 6)
                .padding(.bottom, 2)
        }
        .padding(4)
        .modifier(BubbleBackground(outgoing: outgoing))
    }

    /// 檔案／音樂：檔案列在上、說明＋時間在下
    private func fileBubble<Content: View>(caption: FormattedText, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            senderLabel
            replyHeader
            content()
            BubbleContentLayout(maxWidth: 320) {
                if !caption.text.isEmpty { captionText(caption) }
                meta
            }
            ReactionChips(message: message, onAccent: onAccent)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .modifier(BubbleBackground(outgoing: outgoing))
    }

    /// 沒有泡泡的訊息（貼圖、圓形影片）用的時間＋打勾：放在半透明小膠囊裡
    private var floatingMeta: some View {
        HStack(spacing: 4) {
            Text(TimeFormat.short(message.dateValue)).font(.caption2.monospacedDigit())
            if let status { StatusTicks(status: status, color: .white) }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(Capsule().fill(.black.opacity(0.35)))
    }

    private var textBubble: some View {
        VStack(alignment: .leading, spacing: 3) {
            senderLabel
            replyHeader
            // 泡泡寬度貼合內容：文字與「時間＋打勾」取較寬者，不再撐滿整行
            BubbleContentLayout(maxWidth: 540) {
                if let preview = linkPreview {
                    // A11：文字＋連結預覽卡當成一塊內容，時間仍排在右下
                    VStack(alignment: .leading, spacing: 6) {
                        if preview.showAboveText { LinkPreviewCard(preview: preview, outgoing: onAccent) }
                        bodyTextView
                        if !preview.showAboveText { LinkPreviewCard(preview: preview, outgoing: onAccent) }
                    }
                } else {
                    bodyTextView
                }
                meta
            }
            ReactionChips(message: message, onAccent: onAccent)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .modifier(BubbleBackground(outgoing: outgoing))
    }

    /// 泡泡模式：群組裡別人的訊息，一串的第一則顯示名字（M3：對象色）
    @ViewBuilder
    private var senderLabel: some View {
        if !outgoing, isGroup, firstOfRun {
            Text(senderName).font(.system(size: 12 * ui, weight: .semibold)).foregroundStyle(nameStyle)
        }
    }

    /// 泡泡內右下角的時間
    private var meta: some View {
        metaRow(onAccent: onAccent)
    }

    /// 時間＋已編輯＋自毀＋回覆數（M6）＋已讀勾
    private func metaRow(onAccent: Bool) -> some View {
        HStack(spacing: 4) {
            if let n = message.interactionInfo?.replyInfo?.replyCount, n > 0 {
                HStack(spacing: 2) {
                    Image(systemName: "arrowshape.turn.up.left.fill").font(.system(size: 9))
                    Text("\(n)")
                }
                .help(L("%d 則回覆", n))
            }
            if message.editDate > 0 { Text(L("已編輯")) }
            if message.autoDeleteIn > 0 || message.selfDestructIn > 0 {
                Image(systemName: "timer")
            }
            Text(TimeFormat.short(message.dateValue)).monospacedDigit()
            if let status {
                StatusTicks(status: status, color: onAccent ? .white.opacity(0.9) : AccentTheme.current.color)
            }
        }
        .font(.system(size: 11 * ui))
        .foregroundStyle(onAccent ? AnyShapeStyle(.white.opacity(0.75)) : AnyShapeStyle(.secondary))
        .fixedSize()
    }
}

/// 被回覆訊息的摘要
struct ReplyInfo {
    let messageId: Int64
    let name: String
    let text: String
    /// M5：被引用者的對象色
    var colorIndex: Int = 5
    /// M5：被引用的是照片／影片時的小縮圖
    var thumb: Minithumbnail? = nil
}

private struct BubbleBackground: ViewModifier {
    let outgoing: Bool
    @Environment(\.chatHasBackground) private var hasBackground
    @Environment(\.colorScheme) private var scheme

    private var incomingFill: AnyShapeStyle {
        // C2：鋪了背景時，半透明灰底會看不清楚 → 改用不透明白（深色模式用深灰）
        guard hasBackground else { return AnyShapeStyle(.quaternary) }
        return AnyShapeStyle(scheme == .dark ? Color(white: 0.17) : Color.white)
    }

    func body(content: Content) -> some View {
        content
            .foregroundStyle(outgoing ? .white : .primary)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(outgoing ? AnyShapeStyle(.tint) : incomingFill)
            )
    }
}

/// 泡泡內容排版：第 1 個子 view 是訊息文字（靠左、可換行），第 2 個是時間＋打勾（靠右下）。
/// 寬度 = max(文字寬, 時間寬)，上限 maxWidth；這樣短訊息的泡泡會貼合內容。
struct BubbleContentLayout: Layout {
    var maxWidth: CGFloat
    var spacing: CGFloat = 2

    private func limit(_ proposal: ProposedViewSize) -> CGFloat {
        min(proposal.width ?? maxWidth, maxWidth)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // 只有 1 個子 view = 沒有文字（例如沒說明的圖片），只排時間＋打勾
        if subviews.count == 1 {
            let meta = subviews[0].sizeThatFits(.unspecified)
            return CGSize(width: min(meta.width, limit(proposal)), height: meta.height)
        }
        guard subviews.count == 2 else { return .zero }
        let width = limit(proposal)
        let text = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        let meta = subviews[1].sizeThatFits(.unspecified)
        let w = min(max(text.width, meta.width), width)
        return CGSize(width: w, height: text.height + spacing + meta.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        if subviews.count == 1 {
            subviews[0].place(at: CGPoint(x: bounds.maxX, y: bounds.minY), anchor: .topTrailing,
                              proposal: .unspecified)
            return
        }
        guard subviews.count == 2 else { return }
        let text = subviews[0].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: bounds.width, height: text.height))
        subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.minY + text.height + spacing),
                          anchor: .topTrailing, proposal: .unspecified)
    }
}

/// C2：折角方形貼圖圖示（外框＋右下折角＋笑臉）
private struct StickerGlyph: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let lw = max(1.5, w * 0.08)
            let r = w * 0.26, fold = w * 0.34
            var outline = Path()
            outline.move(to: CGPoint(x: r, y: 0))
            outline.addLine(to: CGPoint(x: w - r, y: 0))
            outline.addQuadCurve(to: CGPoint(x: w, y: r), control: CGPoint(x: w, y: 0))
            outline.addLine(to: CGPoint(x: w, y: h - fold))
            outline.addLine(to: CGPoint(x: w - fold, y: h))
            outline.addLine(to: CGPoint(x: r, y: h))
            outline.addQuadCurve(to: CGPoint(x: 0, y: h - r), control: CGPoint(x: 0, y: h))
            outline.addLine(to: CGPoint(x: 0, y: r))
            outline.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: 0, y: 0))
            var corner = Path()
            corner.move(to: CGPoint(x: w, y: h - fold))
            corner.addQuadCurve(to: CGPoint(x: w - fold, y: h), control: CGPoint(x: w - fold, y: h - fold))
            var smile = Path()
            smile.move(to: CGPoint(x: w * 0.3, y: h * 0.58))
            smile.addQuadCurve(to: CGPoint(x: w * 0.62, y: h * 0.58), control: CGPoint(x: w * 0.46, y: h * 0.74))
            let style = StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round)
            ctx.stroke(outline, with: .foreground, style: style)
            ctx.stroke(corner, with: .foreground, style: style)
            ctx.stroke(smile, with: .foreground, style: style)
            let eye = w * 0.075
            ctx.fill(Path(ellipseIn: CGRect(x: w * 0.33 - eye, y: h * 0.38 - eye, width: eye * 2, height: eye * 2)), with: .foreground)
            ctx.fill(Path(ellipseIn: CGRect(x: w * 0.59 - eye, y: h * 0.38 - eye, width: eye * 2, height: eye * 2)), with: .foreground)
        }
    }
}
