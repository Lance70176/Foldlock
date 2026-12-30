import AppKit
import SwiftUI
import TDLibKit

// MARK: - 右鍵攔截

/// 疊在泡泡上的透明層：只攔右鍵（呼叫 onRightClick），左鍵照常穿透給底下的連結、圖片
struct RightClickCatcher: NSViewRepresentable {
    let onRightClick: () -> Void

    final class CatcherView: NSView {
        var onRightClick: (() -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            // 只有右鍵（或 Control＋左鍵）時才接手，其他事件讓給下面的 SwiftUI 內容
            guard let e = NSApp.currentEvent else { return nil }
            let isRight = e.type == .rightMouseDown
                || (e.type == .leftMouseDown && e.modifierFlags.contains(.control))
            return isRight ? super.hitTest(point) : nil
        }

        override func rightMouseDown(with event: NSEvent) { onRightClick?() }

        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control) { onRightClick?() } else { super.mouseDown(with: event) }
        }
    }

    func makeNSView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.onRightClick = onRightClick
        return v
    }

    func updateNSView(_ v: CatcherView, context: Context) { v.onRightClick = onRightClick }
}

// MARK: - 右鍵時的選取文字

enum SelectionGrabber {
    /// 目前畫面上選取的文字（右鍵當下呼叫）。SwiftUI 可選取文字拿不到選取範圍，
    /// 所以送一次系統「拷貝」讀出來，再把剪貼簿原本的內容放回去（只按右鍵不會改到剪貼簿）
    static func current() -> String? {
        let pb = NSPasteboard.general
        let saved: [NSPasteboardItem] = (pb.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for t in item.types {
                if let d = item.data(forType: t) { copy.setData(d, forType: t) }
            }
            return copy
        }
        let before = pb.changeCount
        guard NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil),
              pb.changeCount != before else { return nil }
        let text = pb.string(forType: .string)
        pb.clearContents()
        if !saved.isEmpty { pb.writeObjects(saved) }
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    /// 選取的文字屬於這則訊息才採用（比對原文與網址解碼後的顯示文字；忽略空白差異）
    static func belongs(_ selection: String, to message: String) -> Bool {
        func squash(_ s: String) -> String { s.filter { !$0.isWhitespace } }
        let sel = squash(selection)
        guard !sel.isEmpty else { return false }
        return squash(message).contains(sel) || squash(URLDecoding.decodeURLs(in: message)).contains(sel)
    }
}

// MARK: - 右鍵選單（上方表情列＋功能清單，仿官方 App）

struct MessageMenu: View {
    @EnvironmentObject private var telegram: TelegramService
    let message: Message
    let copyText: String
    /// 右鍵時這則訊息裡有選取的文字 → 拷貝只拷這段
    var selectedText: String? = nil
    let onReply: () -> Void
    let onEdit: (() -> Void)?
    let onDelete: () -> Void
    /// 進入多選模式（從這則開始勾）
    let onSelect: () -> Void
    let dismiss: () -> Void

    @State private var reactions: [String] = []
    @State private var props: MessageProperties?
    /// 按了「轉傳」：選單換成聊天清單
    @State private var choosingForward = false

    var body: some View {
        if choosingForward {
            ForwardChatList(
                onPick: { id in
                    dismiss()
                    telegram.startForward([message], to: id)
                },
                onBack: { choosingForward = false }
            )
            .frame(width: 320, height: 420)
        } else {
            mainMenu
        }
    }

    private var mainMenu: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 表情列
            HStack(spacing: 2) {
                if reactions.isEmpty {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 36)
                }
                ForEach(reactions, id: \.self) { emoji in
                    Button {
                        Task { await telegram.toggleReaction(message, emoji: emoji) }
                        dismiss()
                    } label: {
                        Text(emoji).font(.system(size: 24))
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(isChosen(emoji) ? AccentTheme.current.color.opacity(0.25) : .clear))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)

            Divider()

            VStack(alignment: .leading, spacing: 0) {
                item(L("回覆"), "arrowshape.turn.up.left") { onReply() }
                // 媒體與檔案各有自己的功能（仿官方）：媒體＝拷貝媒體＋另存為；檔案＝另存為＋在 Finder 中顯示
                if let a = attachment, props?.canBeSaved != false {
                    if a.isMedia || a.isImage {
                        item(L("拷貝媒體"), "photo.on.rectangle") {
                            Task { await telegram.copyMedia(a.file, isImage: a.isImage) }
                        }
                    }
                    item(L("另存為…"), "square.and.arrow.down") {
                        Task { await telegram.saveAs(a.file, suggestedName: a.name) }
                    }
                    if !a.isMedia, telegram.localPath(for: a.file) != nil {
                        item(L("在 Finder 中顯示"), "folder") { telegram.revealInFinder(a.file) }
                    }
                }
                if let onEdit { item(L("編輯"), "pencil") { onEdit() } }
                if let selectedText {
                    item(L("拷貝選取的文字"), "text.cursor") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(selectedText, forType: .string)
                    }
                }
                // 沒有說明文字的媒體／檔案：不顯示拷貝文字
                if attachment == nil || !copyText.isEmpty {
                    item(selectedText == nil ? L("拷貝文字") : L("拷貝整則訊息"), "doc.on.doc", enabled: !copyText.isEmpty) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(copyText, forType: .string)
                    }
                }
                if props?.canGetLink == true {
                    item(L("拷貝訊息連結"), "link") { Task { await telegram.copyLink(message) } }
                }
                if props?.canBePinned == true {
                    if message.isPinned {
                        item(L("取消置頂"), "pin.slash") { Task { await telegram.setPinned(message, pinned: false) } }
                    } else {
                        item(L("置頂"), "pin") { Task { await telegram.setPinned(message, pinned: true) } }
                    }
                }
                if props?.canBeForwarded ?? true {
                    item(L("轉傳"), "arrowshape.turn.up.right", submenu: true) { choosingForward = true }
                }
                item(L("選取"), "checkmark.circle") { onSelect() }
                Divider().padding(.vertical, 4)
                item(L("刪除"), "trash", destructive: true) { onDelete() }
            }
            .padding(6)
        }
        .frame(width: 320)
        .task {
            async let r = telegram.quickReactions(for: message)
            async let p = telegram.properties(of: message)
            reactions = await r
            props = await p
        }
    }

    /// 訊息附帶的媒體或檔案（右鍵選單據此顯示不同功能）
    private struct Attachment: Equatable {
        let file: File
        /// 另存時預設的檔名
        let name: String
        /// 媒體（照片／影片／GIF／圓形影片）還是檔案（文件／音樂／語音）
        let isMedia: Bool
        var isImage = false

        static func == (a: Attachment, b: Attachment) -> Bool { a.file.id == b.file.id }
    }

    private var attachment: Attachment? {
        let fallback = "Foldlock-\(message.id)"
        switch message.content {
        case .messagePhoto(let p):
            guard let big = p.photo.sizes.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
            return Attachment(file: big.photo, name: fallback + ".jpg", isMedia: true, isImage: true)
        case .messageVideo(let v):
            return Attachment(file: v.video.video, name: v.video.fileName.nonEmpty ?? fallback + ".mp4", isMedia: true)
        case .messageAnimation(let a):
            return Attachment(file: a.animation.animation, name: a.animation.fileName.nonEmpty ?? fallback + ".mp4", isMedia: true)
        case .messageVideoNote(let n):
            return Attachment(file: n.videoNote.video, name: fallback + ".mp4", isMedia: true)
        case .messageDocument(let d):
            return Attachment(file: d.document.document, name: d.document.fileName.nonEmpty ?? fallback, isMedia: false,
                              isImage: ViewableImage(message) != nil)
        case .messageAudio(let a):
            return Attachment(file: a.audio.audio, name: a.audio.fileName.nonEmpty ?? fallback + ".mp3", isMedia: false)
        case .messageVoiceNote(let v):
            return Attachment(file: v.voiceNote.voice, name: fallback + ".ogg", isMedia: false)
        default:
            return nil
        }
    }

    private func isChosen(_ emoji: String) -> Bool {
        message.interactionInfo?.reactions?.reactions.contains {
            if case .reactionTypeEmoji(let e) = $0.type { return e.emoji == emoji && $0.isChosen }
            return false
        } ?? false
    }

    private func item(_ title: String, _ icon: String, enabled: Bool = true, destructive: Bool = false,
                      submenu: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            if !submenu { dismiss() }
            action()
        } label: {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                if submenu { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
            }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(MenuRowStyle(destructive: destructive))
        .disabled(!enabled)
    }
}

/// 選單列：滑過時反白
private struct MenuRowStyle: SwiftUI.ButtonStyle {
    let destructive: Bool
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
            .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? Color.primary.opacity(0.08) : .clear))
            .onHover { hovering = $0 }
    }
}

// MARK: - 訊息下方的表情回應

struct ReactionChips: View {
    @EnvironmentObject private var telegram: TelegramService
    let message: Message
    /// 放在自己的泡泡（主題色底）裡：改用白色系
    var onAccent = false

    private struct Item {
        let emoji: String
        let count: Int
        let chosen: Bool
        let senders: [MessageSender]
    }

    private var items: [Item] {
        (message.interactionInfo?.reactions?.reactions ?? []).compactMap { r in
            if case .reactionTypeEmoji(let e) = r.type {
                return Item(emoji: e.emoji, count: r.totalCount, chosen: r.isChosen, senders: r.recentSenderIds)
            }
            return nil
        }
    }

    var body: some View {
        if !items.isEmpty {
            HStack(spacing: 4) {
                ForEach(items, id: \.emoji) { r in
                    Button {
                        Task { await telegram.toggleReaction(message, emoji: r.emoji) }
                    } label: {
                        HStack(spacing: 4) {
                            Text(r.emoji).font(.system(size: 15))
                            // R1：3 人以內且知道是誰 → 顯示頭像；否則顯示人數
                            if r.count <= 3, r.senders.count == r.count {
                                HStack(spacing: -5) {
                                    ForEach(Array(r.senders.enumerated()), id: \.offset) { _, s in
                                        senderAvatar(s)
                                            .overlay(Circle().strokeBorder(chipFill(r), lineWidth: 1.5))
                                    }
                                }
                            } else {
                                Text("\(r.count)").font(.system(size: 12, weight: .semibold).monospacedDigit())
                            }
                        }
                        // R2：26pt 高的膠囊
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .background(Capsule().fill(chipFill(r)))
                        .foregroundStyle(r.chosen ? (onAccent ? AccentTheme.current.color : .white)
                                         : (onAccent ? .white : .primary))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 2)
        }
    }

    private func chipFill(_ r: Item) -> Color {
        if r.chosen { return onAccent ? .white : AccentTheme.current.color }
        return onAccent ? .white.opacity(0.2) : AccentTheme.current.color.opacity(0.12)
    }

    @ViewBuilder
    private func senderAvatar(_ s: MessageSender) -> some View {
        switch s {
        case .messageSenderUser(let u):
            let user = telegram.users[u.userId]
            Avatar(title: user.map { [$0.firstName, $0.lastName].filter { !$0.isEmpty }.joined(separator: " ") } ?? "?",
                   id: u.userId, photo: user?.profilePhoto?.small, minithumbnail: user?.profilePhoto?.minithumbnail, size: 18)
        case .messageSenderChat(let c):
            let chat = telegram.chats[c.chatId]
            Avatar(title: chat?.title ?? "?", id: c.chatId, photo: chat?.photo?.small,
                   minithumbnail: chat?.photo?.minithumbnail, size: 18)
        }
    }
}

// MARK: - 轉傳：選擇目標聊天（右鍵選單裡換頁顯示）

struct ForwardChatList: View {
    @EnvironmentObject private var telegram: TelegramService
    let onPick: (Int64) -> Void
    let onBack: () -> Void
    @State private var search = ""
    @FocusState private var focused: Bool

    var body: some View {
        let chats = telegram.forwardTargets(matching: search)
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button(action: onBack) {
                    Image(systemName: "chevron.left").frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help(L("返回"))
                TextField(L("搜尋聊天"), text: $search)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onSubmit { if let c = chats.first { onPick(c.id) } }
            }
            .padding(8)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(chats) { chat in
                        Button { onPick(chat.id) } label: {
                            HStack(spacing: 10) {
                                if telegram.isSavedMessages(chat.id) {
                                    SavedMessagesAvatar(size: 26)
                                } else {
                                    Avatar(title: chat.title, id: chat.id, photo: chat.photo?.small,
                                           minithumbnail: chat.photo?.minithumbnail, size: 26)
                                }
                                Text(telegram.isSavedMessages(chat.id) ? L("儲存的訊息") : chat.title).lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(MenuRowStyle(destructive: false))
                    }
                }
                .padding(6)
            }
        }
        .onAppear { focused = true }
    }
}

// MARK: - 個人資料頁（點頭像）

struct UserProfileView: View {
    @EnvironmentObject private var telegram: TelegramService
    @Environment(\.dismiss) private var dismiss
    let userId: Int64

    @State private var info: UserFullInfo?
    @State private var groups: [Int64] = []
    @State private var copied: String?

    private var user: User? { telegram.users[userId] }

    private var name: String {
        guard let u = user else { return "…" }
        return [u.firstName, u.lastName].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private var username: String? { user?.usernames?.activeUsernames.first }
    private var isBot: Bool { if case .userTypeBot? = user?.type { return true } else { return false } }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .bold))
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(.quaternary))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    Spacer()
                }

                Avatar(title: name, id: userId, photo: user?.profilePhoto?.big,
                       minithumbnail: user?.profilePhoto?.minithumbnail, size: 110)
                VStack(spacing: 3) {
                    Text(name).font(.title2.bold()).multilineTextAlignment(.center)
                    Text(telegram.statusText(userId: userId)).font(.callout).foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    actionButton(L("訊息"), "bubble.left.fill") {
                        dismiss()
                        Task { await telegram.openUser(userId) }
                    }
                    // D4：秘密聊天（機器人不支援）
                    if !isBot && userId != telegram.me?.id {
                        actionButton(L("秘密聊天"), "lock.fill") {
                            dismiss()
                            Task { await telegram.startSecretChat(with: userId) }
                        }
                    }
                    if let username {
                        actionButton(L("分享"), "square.and.arrow.up") { copy("https://t.me/\(username)") }
                    }
                }

                VStack(alignment: .leading, spacing: 0) {
                    if let username {
                        infoRow(L("用戶名稱"), "@\(username)", copyValue: "@\(username)")
                    }
                    if let phone = user?.phoneNumber, !phone.isEmpty {
                        Divider().padding(.leading, 14)
                        infoRow(L("手機號碼"), "+\(phone)", copyValue: "+\(phone)")
                    }
                    if let bio = info?.bio, !bio.text.isEmpty {
                        Divider().padding(.leading, 14)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("個人簡介")).font(.caption).foregroundStyle(.tint)
                            Text(RichText.attributed(bio, outgoing: false)).textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 14).fill(.background.secondary))

                if !groups.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(L("共同群組（%d）", groups.count)).font(.caption.bold()).foregroundStyle(.tint)
                            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 6)
                        ForEach(groups, id: \.self) { id in
                            if let chat = telegram.chats[id] {
                                Button {
                                    dismiss()
                                    NotificationCenter.default.post(name: .openChat, object: nil, userInfo: ["chatId": id])
                                } label: {
                                    HStack(spacing: 10) {
                                        Avatar(title: chat.title, id: chat.id, photo: chat.photo?.small,
                                               minithumbnail: chat.photo?.minithumbnail, size: 30)
                                        Text(chat.title).lineLimit(1)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 14).padding(.vertical, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.bottom, 6)
                    .background(RoundedRectangle(cornerRadius: 14).fill(.background.secondary))
                }

                if let copied {
                    Text(L("已拷貝 %@", copied)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(20)
        }
        .frame(width: 400, height: 560)
        .task {
            await telegram.loadUser(userId)
            info = await telegram.fullInfo(userId: userId)
            groups = await telegram.groupsInCommon(userId: userId)
        }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        copied = s
    }

    private func actionButton(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18))
                Text(title).font(.caption)
            }
            .foregroundStyle(.tint)
            .frame(width: 90, height: 56)
            .background(RoundedRectangle(cornerRadius: 12).fill(.background.secondary))
        }
        .buttonStyle(.plain)
    }

    private func infoRow(_ label: String, _ value: String, copyValue: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.caption).foregroundStyle(.tint)
                Text(value).textSelection(.enabled)
            }
            Spacer()
            Button { copy(copyValue) } label: {
                Image(systemName: "doc.on.doc").foregroundStyle(.tint)
            }
            .buttonStyle(.plain)
            .help(L("拷貝"))
        }
        .padding(14)
    }
}
