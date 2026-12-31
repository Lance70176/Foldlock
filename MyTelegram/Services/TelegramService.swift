import AppKit
import Foundation
import OSLog
import TDLibKit

/// 切換聊天的計時紀錄：log show --predicate 'subsystem == "com.friday.MyTelegram" AND category == "perf"'
let perfLog = Logger(subsystem: "com.friday.MyTelegram", category: "perf")

/// 登入流程的狀態（簡化自 TDLib 的 AuthorizationState）
enum AuthStep: Equatable {
    case starting
    case missingApiKeys
    case waitPhone
    case waitCode(phone: String)
    case waitPassword(hint: String)
    case ready
    case loggingOut
    case closed
    case unsupported(String)
}

/// 聊天列表：主列表（全部）、封存、或使用者自訂的資料夾
enum ChatListKey: Hashable {
    case main
    case archive
    case folder(Int)

    init(_ list: ChatList) {
        switch list {
        case .chatListMain: self = .main
        case .chatListArchive: self = .archive
        case .chatListFolder(let f): self = .folder(f.chatFolderId)
        }
    }

    var tdList: ChatList {
        switch self {
        case .main: return .chatListMain
        case .archive: return .chatListArchive
        case .folder(let id): return .chatListFolder(ChatListFolder(chatFolderId: id))
        }
    }
}

/// 聊天在某個列表中的位置；order 越大越前面
struct ListPosition: Equatable {
    var order: Int64
    var isPinned: Bool
}

/// 聊天列表顯示用的輕量模型（TDLib 的 Chat 是不可變 struct，這裡自己維護可變狀態）
struct ChatItem: Identifiable, Equatable {
    let id: Int64
    var title: String
    var lastMessage: Message?
    var unreadCount: Int
    /// 這個聊天出現在哪些列表、各自的排序（同一個聊天可同時在「全部」和多個資料夾）
    var positions: [ChatListKey: ListPosition]
    /// 對方已讀到的最後一則「我發出的」訊息 id（≤ 此 id 的發出訊息顯示 ✓✓）
    var lastReadOutboxMessageId: Int64
    /// 聊天頭像（small 版本約 160x160）
    var photo: ChatPhotoInfo?
    /// 我已讀到的最後一則訊息 id（開聊天時用來放「未讀訊息」分隔線）
    var lastReadInboxMessageId: Int64 = 0
    /// A9：雲端同步的草稿文字
    var draftText: String = ""
    /// B2：靜音設定（useDefaultMute 時看同類聊天的預設值）
    var muteFor: Int = 0
    var useDefaultMute: Bool = true
    /// B2：有人 @我 還沒讀的數量
    var unreadMentionCount: Int = 0
    /// 私聊／群組／頻道（決定副標題、靜音預設值）
    var type: ChatType? = nil
    /// B1：完整通知設定（改靜音時要整份送回 TDLib）
    var notificationSettings: ChatNotificationSettings? = nil
    /// B1：手動「標示為未讀」
    var isMarkedAsUnread: Bool = false
    /// B1：刪除聊天時可否也為對方刪除
    var canBeDeletedForAllUsers: Bool = false
    var canBeDeletedOnlyForSelf: Bool = false
    /// D4：自毀計時（秒，0 = 關閉）
    var autoDeleteTime: Int = 0
    /// M3：Telegram 指定的顏色編號（名稱、頭像、引用條）
    var accentColorId: Int = -1
}

/// A10：某人在某聊天正在做的動作（輸入、傳照片…）
struct TypingEntry: Equatable {
    let senderId: Int64
    let action: ChatAction
    let at: Foundation.Date
}

/// 自己發出的訊息狀態（對應官方 App 的時鐘、✓、✓✓、驚嘆號）
enum OutgoingStatus {
    case pending, failed, sent, read
}

/// 包裝 TDLib：一個帳號一個 TelegramService／一個 client（D3 多帳號由 AccountManager 管理，
/// 所有 client 共用同一個 TDLibClientManager）。
/// 每個 client 用「MyTelegram 自己的資料夾」→ 全新的獨立授權（session），
/// 不會跟 MyGhost 或其他裝置的 session 共用，所以不會互搶訊息。
@MainActor
final class TelegramService: ObservableObject {
    @Published private(set) var authStep: AuthStep = .starting
    @Published var chats: [Int64: ChatItem] = [:]
    @Published var messages: [Int64: [Message]] = [:]
    @Published var users: [Int64: User] = [:]
    @Published private(set) var me: User?
    @Published var lastError: String?
    /// Bot 按鈕回覆的短提示（toast）；幾秒後自動清掉
    @Published var callbackToast: String?
    /// 正在等 bot 回覆的按鈕（訊息 id＋列＋欄），避免連按
    @Published var pressingButtons = Set<String>()

    // A1：載入更早訊息
    @Published var loadingOlder = Set<Int64>()
    /// 已經載到聊天最開頭的聊天
    @Published var reachedStart = Set<Int64>()

    // A3：通知
    /// 目前開著的聊天（App 在前景且開著這個聊天時不跳通知）
    var activeChatId: Int64?
    /// 由 App 提供：現在要不要隱藏通知內容（App 鎖鎖定中）
    var shouldHideNotificationContent: () -> Bool = { false }
    /// 主列表未讀（未靜音）訊息數，顯示在 Dock 圖示
    @Published var dockUnread = 0

    // A10：正在輸入、上線狀態、群組人數
    @Published var typing: [Int64: [Int64: TypingEntry]] = [:]
    @Published var userStatus: [Int64: UserStatus] = [:]
    @Published var supergroupMembers: [Int64: Int] = [:]
    @Published var basicGroupMembers: [Int64: Int] = [:]
    // B2：私聊／群組／頻道各自的預設靜音秒數
    @Published var scopeMuteFor: [String: Int] = [:]
    // A13：下載進度（0–1）
    @Published var fileProgress: [Int: Double] = [:]
    // A15：置頂訊息有變動時 +1，聊天室據此重新抓
    @Published var pinnedVersion: [Int64: Int] = [:]
    // A14：打開聊天後要跳到哪一則（全域搜尋結果點進去）
    @Published var pendingJump: [Int64: Int64] = [:]
    /// 轉傳草稿：選好對話後先掛在那個聊天的輸入框上方，按送出才真的轉傳
    @Published var pendingForward: [Int64: [Message]] = [:]

    private let manager: TDLibClientManager
    private(set) var client: TDLibClient!

    // D3 多帳號
    let accountId: String
    /// 這個帳號的資料夾（裡面有 tdlib/、files/）
    private let dataDir: URL
    /// 登入完成（帶自己的 User）
    var onReady: ((User?) -> Void)?
    /// 登入後自己的資料有變動
    var onMeUpdated: ((User) -> Void)?
    /// 登出完成後要不要重建 client 回登入頁（只剩一個帳號時要；多帳號時改由 AccountManager 移除）
    var shouldRecreateAfterLogout: () -> Bool = { true }
    /// client 已關閉且不重建
    var onClosed: (() -> Void)?
    /// 被取消新增：關閉後一律不重建
    private var discarded = false
    /// 點通知切帳號後要打開的聊天（主畫面出現時處理）
    @Published var pendingOpenChat: Int64?
    /// D4：秘密聊天狀態（secret chat id → 狀態、金鑰雜湊）
    @Published var secretChats: [Int: SecretChat] = [:]
    /// H2：群組目前上線人數（打開聊天時 TDLib 才會推送）
    @Published var onlineMembers: [Int64: Int] = [:]
    private var loadingLists = Set<ChatListKey>()
    /// 已經從網路補齊過歷史的聊天（只有本機快取的不算）
    private var historyComplete = Set<Int64>()
    /// 每個聊天目前開著幾個畫面（主視窗＋獨立視窗）；歸零才修剪訊息
    var openCounts: [Int64: Int] = [:]
    /// 往上看時先在背景抓好的更早訊息（還沒放進畫面）；捲到頂端時直接拿來顯示
    var prefetchedOlder: [Int64: [Message]] = [:]
    /// 背景預抓已經抓到最早一則了
    var prefetchReachedStart = Set<Int64>()
    var prefetchingOlder = Set<Int64>()
    /// 切換聊天計時：點下的時間（perf log 用）
    var switchStartedAt: [Int64: ContinuousClock.Instant] = [:]

    /// 已下載完成的檔案：TDLib file id → 本機路徑（頭像、圖片）
    @Published private(set) var filePaths: [Int: String] = [:]
    private var requestedFiles = Set<Int>()
    /// 正在下載、下載完要自動開啟的檔案（影片、GIF）
    @Published private(set) var openingFiles = Set<Int>()

    /// 使用者在 Telegram 設定的聊天資料夾（雲端同步）
    @Published private(set) var folders: [ChatFolderInfo] = []
    /// 「全部」在資料夾列中的位置（使用者可以在官方 App 調整）
    @Published private(set) var mainListPosition = 0
    /// 各列表的未讀聊天數（資料夾徽章）
    @Published private(set) var unreadChats: [ChatListKey: Int] = [:]

    /// 某個列表的聊天，依 TDLib 的排序（置頂在最前）
    func sortedChats(in list: ChatListKey) -> [ChatItem] {
        chats.values
            .compactMap { c in c.positions[list].map { (c, $0.order) } }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
    }

    init(manager: TDLibClientManager, dataDir: URL, accountId: String) {
        self.manager = manager
        self.dataDir = dataDir
        self.accountId = accountId
        makeClient()
        #if DEBUG
        if DemoData.isOn { DemoData.load(into: self) }
        #endif
    }

    #if DEBUG
    /// 示範模式：直接餵進虛構資料，不經過登入（見 DemoData）
    func loadDemo(me: User, updates: [Update], messages: [Int64: [Message]], members: [Int64: Int], unread: [ChatListKey: Int]) {
        self.me = me
        updates.forEach { handle($0) }
        self.messages = messages
        historyComplete = Set(messages.keys)
        supergroupMembers = members
        unreadChats = unread
        reachedStart = Set(messages.keys)
        Task { onReady?(me) } // onReady 在 init 之後才設定，下一輪再通知
        authStep = .ready
    }
    #endif

    /// 建立 TDLib client。登出後 TDLib 會關閉舊 client（authorizationStateClosed），必須重建新的才能再登入。
    private func makeClient() {
        client = manager.createClient { [weak self] data, client in
            guard let update = try? client.decoder.decode(Update.self, from: data) else { return }
            Task { @MainActor [weak self] in
                // 忽略已關閉的舊 client 送來的更新
                guard let self, client == self.client else { return }
                #if DEBUG
                if DemoData.isOn { return } // 示範模式不登入、不讀金鑰
                #endif
                self.handle(update)
            }
        }
        // TDLib 預設 log 很吵，降到只顯示錯誤
        _ = try? client.execute(query: DTO(SetLogVerbosityLevel(newVerbosityLevel: 1)))
    }

    private func resetState() {
        chats = [:]
        messages = [:]
        users = [:]
        filePaths = [:]
        requestedFiles = []
        openingFiles = []
        folders = []
        unreadChats = [:]
        loadingLists = []
        historyComplete = []
        switchStartedAt = [:]
        openCounts = [:]
        prefetchedOlder = [:]
        prefetchReachedStart = []
        prefetchingOlder = []
        me = nil
    }

    /// 取消新增帳號：關閉 client（TDLib 關閉完成後 AccountManager 才刪資料夾）
    func closeClient() {
        discarded = true
        Task { _ = try? await client.close() }
    }

    // MARK: - Updates

    private func handle(_ update: Update) {
        switch update {
        case .updateAuthorizationState(let u):
            handleAuth(u.authorizationState)

        case .updateNewChat(let u):
            let c = u.chat
            chats[c.id] = ChatItem(
                id: c.id,
                title: c.title,
                lastMessage: c.lastMessage,
                unreadCount: c.unreadCount,
                positions: [:],
                lastReadOutboxMessageId: c.lastReadOutboxMessageId,
                photo: c.photo,
                lastReadInboxMessageId: c.lastReadInboxMessageId,
                draftText: Self.draftText(c.draftMessage),
                muteFor: c.notificationSettings.muteFor,
                useDefaultMute: c.notificationSettings.useDefaultMuteFor,
                unreadMentionCount: c.unreadMentionCount,
                type: c.type,
                notificationSettings: c.notificationSettings,
                isMarkedAsUnread: c.isMarkedAsUnread,
                canBeDeletedForAllUsers: c.canBeDeletedForAllUsers,
                canBeDeletedOnlyForSelf: c.canBeDeletedOnlyForSelf,
                autoDeleteTime: c.messageAutoDeleteTime,
                accentColorId: c.accentColorId
            )
            applyPositions(c.positions, chatId: c.id)

        case .updateChatFolders(let u):
            let known = Set(folders.map(\.id))
            folders = u.chatFolders
            mainListPosition = u.mainChatListPosition
            // 新出現的資料夾先載入一次，才拿得到它的聊天與未讀徽章
            for f in u.chatFolders where !known.contains(f.id) {
                Task { await loadAllChats(in: .folder(f.id)) }
            }

        case .updateUnreadChatCount(let u):
            unreadChats[ChatListKey(u.chatList)] = u.unreadCount

        case .updateChatPhoto(let u):
            chats[u.chatId]?.photo = u.photo

        case .updateFile(let u):
            record(u.file)
            let f = u.file
            if f.local.isDownloadingCompleted {
                fileProgress[f.id] = nil
            } else if f.local.isDownloadingActive {
                let total = max(f.expectedSize, f.size)
                if total > 0 { fileProgress[f.id] = Double(f.local.downloadedSize) / Double(total) }
            }

        case .updateChatTitle(let u):
            chats[u.chatId]?.title = u.title

        case .updateChatLastMessage(let u):
            chats[u.chatId]?.lastMessage = u.lastMessage
            applyPositions(u.positions, chatId: u.chatId)

        case .updateChatPosition(let u):
            applyPositions([u.position], chatId: u.chatId)

        case .updateChatReadInbox(let u):
            chats[u.chatId]?.unreadCount = u.unreadCount
            chats[u.chatId]?.lastReadInboxMessageId = u.lastReadInboxMessageId

        case .updateChatReadOutbox(let u):
            // 對方讀了我的訊息 → ✓ 變 ✓✓
            chats[u.chatId]?.lastReadOutboxMessageId = u.lastReadOutboxMessageId

        case .updateNewMessage(let u):
            let m = u.message
            if messages[m.chatId] != nil, !(messages[m.chatId]!.contains { $0.id == m.id }) {
                messages[m.chatId]!.append(m)
            }

        case .updateMessageSendSucceeded(let u):
            replace(oldId: u.oldMessageId, with: u.message)

        case .updateMessageSendFailed(let u):
            replace(oldId: u.oldMessageId, with: u.message)

        case .updateNotificationGroup(let u):
            NotificationManager.shared.handle(u, service: self)

        case .updateUnreadMessageCount(let u):
            if case .chatListMain = u.chatList {
                dockUnread = u.unreadUnmutedCount
                AccountManager.shared.refreshBadge() // Dock 顯示所有帳號加總
            }

        case .updateUser(let u):
            users[u.user.id] = u.user
            userStatus[u.user.id] = u.user.status
            // 自己的資料改了（改名、換頭像、改用戶名稱）→ 工具列頭像、帳號名稱跟著更新
            if let me, u.user.id == me.id {
                self.me = u.user
                onMeUpdated?(u.user)
            }

        case .updateMessageInteractionInfo(let u):
            refreshMessage(chatId: u.chatId, messageId: u.messageId)
        case .updateMessageIsPinned(let u):
            refreshMessage(chatId: u.chatId, messageId: u.messageId)
            // A15：通知聊天室重新抓置頂訊息
            pinnedVersion[u.chatId, default: 0] += 1

        case .updateUserStatus(let u):
            userStatus[u.userId] = u.status

        // A5：訊息被編輯、刪除
        case .updateMessageContent(let u):
            refreshMessage(chatId: u.chatId, messageId: u.messageId)
        case .updateMessageContentOpened(let u):
            // 語音已聽：藍點消失
            refreshMessage(chatId: u.chatId, messageId: u.messageId)
        case .updateMessageEdited(let u):
            refreshMessage(chatId: u.chatId, messageId: u.messageId)
        case .updateDeleteMessages(let u):
            if u.isPermanent {
                let gone = Set(u.messageIds)
                messages[u.chatId]?.removeAll { gone.contains($0.id) }
            }

        // A9：草稿
        case .updateChatDraftMessage(let u):
            chats[u.chatId]?.draftText = Self.draftText(u.draftMessage)
            applyPositions(u.positions, chatId: u.chatId)

        // A10：正在輸入
        case .updateChatAction(let u):
            handleChatAction(u)
        case .updateSupergroup(let u):
            supergroupMembers[u.supergroup.id] = u.supergroup.memberCount
        case .updateBasicGroup(let u):
            basicGroupMembers[u.basicGroup.id] = u.basicGroup.memberCount

        // B2：靜音、@提及
        case .updateChatNotificationSettings(let u):
            chats[u.chatId]?.muteFor = u.notificationSettings.muteFor
            chats[u.chatId]?.useDefaultMute = u.notificationSettings.useDefaultMuteFor
            chats[u.chatId]?.notificationSettings = u.notificationSettings
        case .updateChatIsMarkedAsUnread(let u):
            chats[u.chatId]?.isMarkedAsUnread = u.isMarkedAsUnread
        case .updateScopeNotificationSettings(let u):
            scopeMuteFor[Self.scopeKey(u.scope)] = u.notificationSettings.muteFor
        case .updateChatUnreadMentionCount(let u):
            chats[u.chatId]?.unreadMentionCount = u.unreadMentionCount
        case .updateMessageMentionRead(let u):
            chats[u.chatId]?.unreadMentionCount = u.unreadMentionCount

        // D4：秘密聊天
        case .updateSecretChat(let u):
            secretChats[u.secretChat.id] = u.secretChat
        case .updateChatMessageAutoDeleteTime(let u):
            chats[u.chatId]?.autoDeleteTime = u.messageAutoDeleteTime
        case .updateChatAccentColors(let u):
            chats[u.chatId]?.accentColorId = u.accentColorId
        case .updateChatOnlineMemberCount(let u):
            onlineMembers[u.chatId] = u.onlineMemberCount

        default:
            break
        }
    }

    /// 傳送中的暫時訊息被伺服器確認（或失敗）後，換成帶正式 id 的訊息
    private func replace(oldId: Int64, with m: Message) {
        if let idx = messages[m.chatId]?.firstIndex(where: { $0.id == oldId }) {
            messages[m.chatId]![idx] = m
        }
        if chats[m.chatId]?.lastMessage?.id == oldId {
            chats[m.chatId]?.lastMessage = m
        }
    }

    /// 自己發出的訊息狀態；別人發的訊息回傳 nil
    func outgoingStatus(of m: Message) -> OutgoingStatus? {
        guard m.isOutgoing else { return nil }
        switch m.sendingState {
        case .messageSendingStatePending: return .pending
        case .messageSendingStateFailed: return .failed
        case nil: break
        }
        // 「儲存的訊息」（跟自己的聊天）沒有對方，直接視為已讀
        if let me, m.chatId == me.id { return .read }
        let lastRead = chats[m.chatId]?.lastReadOutboxMessageId ?? 0
        return m.id <= lastRead ? .read : .sent
    }

    /// 套用聊天在各列表中的位置；order == 0 代表已從該列表移除
    private func applyPositions(_ positions: [ChatPosition], chatId: Int64) {
        for p in positions {
            let key = ChatListKey(p.list)
            if p.order.rawValue == 0 {
                chats[chatId]?.positions[key] = nil
            } else {
                chats[chatId]?.positions[key] = ListPosition(order: p.order.rawValue, isPinned: p.isPinned)
            }
        }
    }

    private func handleAuth(_ state: AuthorizationState) {
        switch state {
        case .authorizationStateWaitTdlibParameters:
            sendTdlibParameters()
        case .authorizationStateWaitPhoneNumber:
            authStep = .waitPhone
        case .authorizationStateWaitCode(let s):
            authStep = .waitCode(phone: s.codeInfo.phoneNumber)
        case .authorizationStateWaitPassword(let s):
            authStep = .waitPassword(hint: s.passwordHint)
        case .authorizationStateReady:
            authStep = .ready
            Task { await onReady() }
        case .authorizationStateLoggingOut:
            authStep = .loggingOut
        case .authorizationStateClosing:
            authStep = .closed
        case .authorizationStateClosed:
            // 登出完成（本機資料已被 TDLib 刪除）
            authStep = .closed
            resetState()
            if !discarded && shouldRecreateAfterLogout() {
                makeClient() // 唯一的帳號 → 開新 client，回到登入頁
            } else {
                onClosed?() // 多帳號 → 交給 AccountManager 移除這個帳號
            }
        case .authorizationStateWaitRegistration:
            authStep = .unsupported(L("此手機號碼尚未註冊 Telegram，請先用官方 App 註冊。"))
        case .authorizationStateWaitOtherDeviceConfirmation:
            authStep = .unsupported(L("請改用手機號碼登入（QR 登入尚未實作）。"))
        case .authorizationStateWaitEmailAddress, .authorizationStateWaitEmailCode:
            authStep = .unsupported(L("此帳號需要 Email 驗證，尚未實作。"))
        case .authorizationStateWaitPremiumPurchase:
            authStep = .unsupported(L("此帳號需要 Premium 才能登入，尚未實作。"))
        }
    }

    /// 使用者在 App 內輸入 API 金鑰後呼叫：存進 Keychain 並繼續 TDLib 初始化
    func saveApiKeys(_ keys: ApiKeyStore.Keys) {
        do {
            try ApiKeyStore.save(keys)
            authStep = .starting
            sendTdlibParameters()
        } catch { report(error) }
    }

    private func sendTdlibParameters() {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let keys = ApiKeyStore.load() else {
            authStep = .missingApiKeys
            return
        }
        let apiId = keys.apiId
        let apiHash = keys.apiHash

        // MyTelegram 自己的資料夾 = 自己的 session。千萬不要指到其他程式的 session 檔。
        // 第一個帳號沿用舊位置（Application Support/MyTelegram），其他帳號在 accounts/<id>/
        let db = dataDir.appendingPathComponent("tdlib", isDirectory: true)
        let files = dataDir.appendingPathComponent("files", isDirectory: true)
        try? FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)

        let os = ProcessInfo.processInfo.operatingSystemVersion
        let appVersion = info["CFBundleShortVersionString"] as? String ?? "0.1"

        Task {
            do {
                try await client.setTdlibParameters(
                    apiHash: apiHash,
                    apiId: apiId,
                    applicationVersion: appVersion,
                    databaseDirectory: db.path,
                    databaseEncryptionKey: Data(),
                    deviceModel: "Mac",
                    filesDirectory: files.path,
                    systemLanguageCode: Locale.preferredLanguages.first ?? "en",
                    systemVersion: "macOS \(os.majorVersion).\(os.minorVersion)",
                    useChatInfoDatabase: true,
                    useFileDatabase: true,
                    useMessageDatabase: true,
                    useSecretChats: true, // D4 秘密聊天
                    useTestDc: false
                )
            } catch {
                report(error)
            }
        }
    }

    private func onReady() async {
        me = try? await client.getMe()
        onReady?(me)
        await enableNotifications()
        await loadAllChats(in: .main)
        // 封存列表也載一次，「封存的聊天」入口才知道有沒有東西、未讀幾個
        await loadAllChats(in: .archive)
    }

    /// 反覆呼叫 loadChats 直到 TDLib 回 404（代表該列表全部載入完）
    func loadAllChats(in list: ChatListKey) async {
        guard !loadingLists.contains(list) else { return }
        loadingLists.insert(list)
        defer { loadingLists.remove(list) }
        await loadChatPages(in: list)
        if list == .main { await preloadTopChats() }
    }

    /// 先從本機資料庫讀進前幾個聊天的最近訊息（不走網路），點進去時馬上有東西顯示
    private func preloadTopChats(count: Int = 20) async {
        let start = ContinuousClock.now
        var n = 0
        for c in sortedChats(in: .main).prefix(count) where messages[c.id] == nil {
            await loadLocalHistory(chatId: c.id)
            n += 1
        }
        perfLog.notice("preload local history chats=\(n, privacy: .public) took=\(Self.ms(since: start), privacy: .public)ms")
    }

    private func loadChatPages(in list: ChatListKey) async {
        for _ in 0..<20 {
            do {
                try await client.loadChats(chatList: list.tdList, limit: 100)
            } catch let e as TDLibKit.Error where e.code == 404 {
                return
            } catch {
                // 資料夾被刪除等情況會回錯誤；背景載入不必跳警告
                if list == .main { report(error) }
                return
            }
        }
    }

    // MARK: - Auth actions

    func submitPhone(_ phone: String) async {
        do {
            try await client.setAuthenticationPhoneNumber(phoneNumber: phone, settings: nil)
        } catch { report(error) }
    }

    func submitCode(_ code: String) async {
        do {
            try await client.checkAuthenticationCode(code: code)
        } catch { report(error) }
    }

    func submitPassword(_ password: String) async {
        do {
            try await client.checkAuthenticationPassword(password: password)
        } catch { report(error) }
    }

    /// 只登出「MyTelegram 這個 session」，不影響手機或 MyGhost 的授權。
    /// TDLib 會在登出時刪除本機資料庫（訊息快取、檔案）。
    func logOut() async {
        resetState() // 先清掉畫面上的資料，不用等伺服器回應
        // 最後一個帳號登出才清掉自訂背景（多帳號時其他帳號還在用）
        if AccountManager.shared.records.count <= 1 { ChatBackgroundStyle.removeCustomImage() }
        do {
            try await client.logOut()
        } catch { report(error) }
    }

    // MARK: - Chat actions

    func open(chatId: Int64) async {
        activeChatId = chatId
        openCounts[chatId, default: 0] += 1
        let start = switchStartedAt[chatId] ?? .now
        // openChat 跟讀歷史同時進行，不用等它回來
        async let opened: Void = { _ = try? await self.client.openChat(chatId: chatId) }()
        if !historyComplete.contains(chatId) {
            // 本機快取先顯示（幾毫秒），網路補齊在後面
            if messages[chatId] == nil {
                await loadLocalHistory(chatId: chatId)
                perfLog.notice("chat \(chatId, privacy: .public) local history n=\(self.messages[chatId]?.count ?? 0, privacy: .public) +\(Self.ms(since: start), privacy: .public)ms")
            }
            await loadHistory(chatId: chatId)
            historyComplete.insert(chatId)
            perfLog.notice("chat \(chatId, privacy: .public) full history n=\(self.messages[chatId]?.count ?? 0, privacy: .public) +\(Self.ms(since: start), privacy: .public)ms")
        }
        _ = await opened
        await markRead(chatId: chatId)
    }

    /// 只讀 TDLib 本機資料庫（不連網，通常幾毫秒）；讀到就先放進 messages 讓畫面有東西
    func loadLocalHistory(chatId: Int64, limit: Int = 30) async {
        guard let res = try? await client.getChatHistory(
            chatId: chatId, fromMessageId: 0, limit: limit, offset: 0, onlyLocal: true),
              let batch = res.messages, !batch.isEmpty else { return }
        var merged = Dictionary(uniqueKeysWithValues: (messages[chatId] ?? []).map { ($0.id, $0) })
        for m in batch { merged[m.id] = m }
        messages[chatId] = merged.values.sorted { $0.id < $1.id }
    }

    static func ms(since start: ContinuousClock.Instant) -> Int {
        let d = ContinuousClock.now - start
        return Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)
    }

    func close(chatId: Int64) async {
        if activeChatId == chatId { activeChatId = nil }
        let left = max(0, (openCounts[chatId] ?? 1) - 1)
        openCounts[chatId] = left == 0 ? nil : left
        if left == 0 { trimHistory(chatId: chatId) }
        _ = try? await client.closeChat(chatId: chatId)
    }

    /// TDLib 第一次通常只回本地快取的幾則，所以多拉幾次湊到 50 則
    func loadHistory(chatId: Int64, want: Int = 50) async {
        var collected: [Message] = []
        var fromId: Int64 = 0
        for _ in 0..<5 where collected.count < want {
            do {
                let res = try await client.getChatHistory(
                    chatId: chatId, fromMessageId: fromId, limit: want - collected.count,
                    offset: 0, onlyLocal: false
                )
                guard let batch = res.messages, !batch.isEmpty else { break }
                collected.append(contentsOf: batch)
                fromId = batch.last!.id
            } catch {
                report(error)
                break
            }
        }
        // TDLib 回傳新→舊，畫面需要舊→新
        let existing = messages[chatId] ?? []
        var merged = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        for m in collected { merged[m.id] = m }
        messages[chatId] = merged.values.sorted { $0.id < $1.id }
    }

    /// 有未讀（或 @ 提及）才標已讀；捲動時頻繁觸發用，避免每次都打 API
    func markReadIfUnread(chatId: Int64) async {
        guard let c = chats[chatId], c.unreadCount > 0 || c.unreadMentionCount > 0 else { return }
        await markRead(chatId: chatId)
    }

    func markRead(chatId: Int64) async {
        guard let last = messages[chatId]?.last else { return }
        _ = try? await client.viewMessages(
            chatId: chatId, forceRead: true, messageIds: [last.id], source: nil
        )
        // 一併清掉 @ 提及與表情回應的未讀標記（否則列表上的 @ 會一直留著）
        if (chats[chatId]?.unreadMentionCount ?? 0) > 0 {
            _ = try? await client.readAllChatMentions(chatId: chatId)
        }
        _ = try? await client.readAllChatReactions(chatId: chatId)
    }

    /// 被回覆訊息的快取（不在目前載入範圍內的才需要另外抓）
    struct MessageRef: Hashable { let chatId: Int64; let messageId: Int64 }
    @Published private(set) var replyTargets: [MessageRef: Message] = [:]
    private var fetchingReplies = Set<MessageRef>()

    /// 找被回覆的訊息：先看已載入的訊息，再看快取；都沒有就向 TDLib 抓一次
    func replyTarget(chatId: Int64, messageId: Int64) -> Message? {
        if let m = messages[chatId]?.first(where: { $0.id == messageId }) { return m }
        let ref = MessageRef(chatId: chatId, messageId: messageId)
        if let m = replyTargets[ref] { return m }
        if !fetchingReplies.contains(ref) {
            fetchingReplies.insert(ref)
            Task {
                if let m = try? await client.getMessage(chatId: chatId, messageId: messageId) {
                    replyTargets[ref] = m
                }
            }
        }
        return nil
    }

    /// 傳送文字；replyTo 有值時作為「回覆」那則訊息送出
    /// entities 的位置以「已去頭尾空白」的文字計算（呼叫端要先 trim）
    func send(text: String, to chatId: Int64, replyTo: Int64? = nil, entities: [TextEntity] = []) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let content = InputMessageContent.inputMessageText(
            InputMessageText(
                clearDraft: true,
                linkPreviewOptions: nil,
                text: FormattedText(entities: trimmed == text ? entities : [], text: trimmed)
            )
        )
        let reply = replyTo.map {
            InputMessageReplyTo.inputMessageReplyToMessage(
                InputMessageReplyToMessage(checklistTaskId: 0, messageId: $0, pollOptionId: "", quote: nil)
            )
        }
        do {
            let sent = try await client.sendMessage(
                chatId: chatId, inputMessageContent: content, options: nil,
                replyMarkup: nil, replyTo: reply, topicId: nil
            )
            if messages[chatId] != nil, !(messages[chatId]!.contains { $0.id == sent.id }) {
                messages[chatId]!.append(sent)
            }
        } catch { report(error) }
    }

    // MARK: - Helpers

    // MARK: - Files (avatars, photos)

    /// 檔案已在本機就回傳路徑，否則 nil（畫面拿到 nil 時呼叫 download 觸發下載）
    func localPath(for file: File?) -> String? {
        guard let file else { return nil }
        if file.local.isDownloadingCompleted, !file.local.path.isEmpty { return file.local.path }
        return filePaths[file.id]
    }

    /// 請 TDLib 下載檔案（同一個檔案只會請求一次）；完成後 filePaths 更新，畫面自動重繪。
    /// priority 1–32，數字越大越優先：頭像用 1、目前看得到的圖片用 16。
    func download(_ file: File?, priority: Int = 1) {
        guard let file else { return }
        if file.local.isDownloadingCompleted { record(file); return }
        guard !requestedFiles.contains(file.id) else { return }
        requestedFiles.insert(file.id)
        Task {
            do {
                let done = try await client.downloadFile(
                    fileId: file.id, limit: 0, offset: 0, priority: priority, synchronous: true
                )
                record(done)
            } catch {
                requestedFiles.remove(file.id) // 失敗（例如斷線）→ 下次出現在畫面時再試
            }
        }
    }

    /// 點影片／GIF：已下載就直接用系統 App 開啟；沒有就以最高優先下載，完成後自動開啟
    func open(_ file: File?) {
        guard let file else { return }
        if let path = localPath(for: file) {
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
            return
        }
        guard !openingFiles.contains(file.id) else { return }
        openingFiles.insert(file.id)
        Task {
            defer { openingFiles.remove(file.id) }
            do {
                let done = try await client.downloadFile(
                    fileId: file.id, limit: 0, offset: 0, priority: 32, synchronous: true
                )
                record(done)
                if let path = localPath(for: done) {
                    NSWorkspace.shared.open(URL(fileURLWithPath: path))
                }
            } catch { report(error) }
        }
    }

    /// 右鍵「拷貝媒體／另存為」用：確保檔案在本機並回傳路徑（還沒下載就以最高優先下載，期間檔案列顯示進度）
    func fetch(_ file: File) async -> String? {
        if let path = localPath(for: file) { return path }
        let marked = openingFiles.insert(file.id).inserted
        defer { if marked { openingFiles.remove(file.id) } }
        do {
            let done = try await client.downloadFile(
                fileId: file.id, limit: 0, offset: 0, priority: 32, synchronous: true
            )
            record(done)
            return localPath(for: done)
        } catch {
            report(error)
            return nil
        }
    }

    func record(_ file: File) {
        guard file.local.isDownloadingCompleted, !file.local.path.isEmpty,
              filePaths[file.id] != file.local.path else { return }
        filePaths[file.id] = file.local.path
    }

    /// 訊息發送者的頭像資訊（用來畫圓形頭像）
    /// 儲存的訊息裡轉傳進來的訊息：當成原作者發的（跟官方「我的收藏」一樣顯示原作者頭像、名字）
    func savedOrigin(of message: Message) -> (id: Int64, title: String, photo: File?)? {
        guard isSavedMessages(message.chatId), let info = message.forwardInfo else { return nil }
        switch info.origin {
        case .messageOriginUser(let o):
            let u = users[o.senderUserId]
            let name = u.map { [$0.firstName, $0.lastName].filter { !$0.isEmpty }.joined(separator: " ") } ?? "…"
            return (o.senderUserId, name, u?.profilePhoto?.small)
        case .messageOriginHiddenUser(let o):
            return (Int64(o.senderName.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }), o.senderName, nil)
        case .messageOriginChat(let o):
            let c = chats[o.senderChatId]
            return (o.senderChatId, c?.title ?? "…", c?.photo?.small)
        case .messageOriginChannel(let o):
            let c = chats[o.chatId]
            return (o.chatId, c?.title ?? "…", c?.photo?.small)
        }
    }

    func senderAvatar(of message: Message) -> (id: Int64, title: String, photo: File?) {
        if let o = savedOrigin(of: message) { return o }
        switch message.senderId {
        case .messageSenderUser(let s):
            let u = users[s.userId]
            let name = u.map { [$0.firstName, $0.lastName].filter { !$0.isEmpty }.joined(separator: " ") } ?? "?"
            return (s.userId, name, u?.profilePhoto?.small)
        case .messageSenderChat(let s):
            let c = chats[s.chatId]
            return (s.chatId, c?.title ?? "?", c?.photo?.small)
        }
    }

    /// M3：對象色編號（0–6）。使用者看 User.accentColorId，頻道／群組身分看 Chat.accentColorId
    func peerColorIndex(id: Int64) -> Int {
        let accent = id > 0 ? users[id]?.accentColorId : chats[id]?.accentColorId
        return PeerColor.index(accent: accent, id: id)
    }

    func peerColorIndex(of message: Message) -> Int {
        peerColorIndex(id: senderKey(of: message))
    }

    /// 用來判斷連續訊息是不是同一個人發的
    /// 「儲存的訊息」＝跟自己的私聊（私聊的 chat id 等於對方 user id）
    func isSavedMessages(_ chatId: Int64) -> Bool {
        guard let me else { return false }
        return chatId == me.id
    }

    func senderKey(of message: Message) -> Int64 {
        if let o = savedOrigin(of: message) { return o.id }
        switch message.senderId {
        case .messageSenderUser(let s): return s.userId
        case .messageSenderChat(let s): return s.chatId
        }
    }

    func senderName(of message: Message) -> String? {
        if case .messageSenderUser(let s) = message.senderId, let u = users[s.userId] {
            return [u.firstName, u.lastName].filter { !$0.isEmpty }.joined(separator: " ")
        }
        if case .messageSenderChat(let s) = message.senderId {
            return chats[s.chatId]?.title
        }
        return nil
    }

    func report(_ error: Swift.Error) {
        #if DEBUG
        if DemoData.isOn { return } // 沒有連線，API 失敗是預期中的
        #endif
        if let e = error as? TDLibKit.Error {
            lastError = "\(e.message)（\(e.code)）"
        } else {
            lastError = error.localizedDescription
        }
    }
}
