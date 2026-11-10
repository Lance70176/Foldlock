import SwiftUI
import TDLibKit

struct MainView: View {
    @EnvironmentObject private var telegram: TelegramService
    @State private var selection: Int64?
    @State private var search = ""
    /// 目前看的列表：全部、某個資料夾、或封存
    @State private var list: ChatListKey = .main

    private var visibleChats: [ChatItem] {
        // 搜尋時一律從「全部」找，比較符合直覺
        let source = telegram.sortedChats(in: search.isEmpty ? list : .main)
        guard !search.isEmpty else { return source }
        return source.filter {
            $0.title.localizedCaseInsensitiveContains(search)
                || (telegram.isSavedMessages($0.id) && L("儲存的訊息").localizedCaseInsensitiveContains(search))
        }
    }

    private var archivedCount: Int { telegram.sortedChats(in: .archive).count }

    var body: some View {
        NavigationSplitView {
            HStack(spacing: 0) {
                if !telegram.folders.isEmpty {
                    FolderRail(selection: $list)
                    Divider()
                }
                chatList
            }
            .navigationSplitViewColumnWidth(min: 340, ideal: 390)
            .toolbar {
                ToolbarItem {
                    Menu {
                        if let me = telegram.me {
                            Text("\(me.firstName) \(me.lastName)")
                        }
                        Button(L("登出此裝置"), role: .destructive) {
                            Task { await telegram.logOut() }
                        }
                    } label: {
                        Image(systemName: "person.crop.circle")
                    }
                }
            }
        } detail: {
            if let id = selection, let chat = telegram.chats[id] {
                ChatView(chat: chat).id(id)
            } else {
                Text(L("選擇一個聊天開始傳訊息"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // 點系統通知、點 @提及 → 切到那個聊天
        .onReceive(NotificationCenter.default.publisher(for: .openChat)) { note in
            guard let id = note.userInfo?["chatId"] as? Int64 else { return }
            search = ""
            if let chat = telegram.chats[id], chat.positions[list] == nil {
                list = chat.positions[.archive] != nil ? .archive : .main
            }
            selection = id
        }
        .onChange(of: list) { _, new in
            Task { await telegram.loadAllChats(in: new) }
        }
    }

    private var chatList: some View {
        List(selection: $selection) {
            if search.isEmpty {
                if list == .archive {
                    Button {
                        list = .main
                    } label: {
                        Label(L("返回全部聊天"), systemImage: "chevron.left")
                    }
                    .buttonStyle(.borderless)
                    .padding(.vertical, 4)
                } else if list == .main, archivedCount > 0 {
                    Button {
                        list = .archive
                    } label: {
                        ArchiveRow(count: archivedCount, unread: telegram.unreadChats[.archive] ?? 0)
                    }
                    .buttonStyle(.plain)
                }
            }
            ForEach(visibleChats) { chat in
                ChatRow(
                    chat: chat,
                    isSaved: telegram.isSavedMessages(chat.id),
                    pinned: chat.positions[search.isEmpty ? list : .main]?.isPinned ?? false,
                    status: chat.lastMessage.flatMap { telegram.outgoingStatus(of: $0) },
                    muted: telegram.isMuted(chat),
                    typing: telegram.typingText(chatId: chat.id),
                    online: telegram.isOnline(chatId: chat.id),
                    showDraft: !chat.draftText.isEmpty && selection != chat.id
                )
                .tag(chat.id)
            }
        }
        .searchable(text: $search, placement: .sidebar, prompt: L("搜尋聊天"))
        .overlay {
            if visibleChats.isEmpty, search.isEmpty, list != .main {
                Text(list == .archive ? L("沒有封存的聊天") : L("這個資料夾沒有聊天"))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// 左側資料夾欄：「全部」＋使用者在 Telegram 設定的資料夾（雲端同步），附未讀徽章
private struct FolderRail: View {
    @EnvironmentObject private var telegram: TelegramService
    @Binding var selection: ChatListKey

    private struct Item: Identifiable {
        let key: ChatListKey
        let name: String
        let icon: String
        var id: ChatListKey { key }
    }

    /// 「全部」依 mainListPosition 插在使用者設定的位置
    private var items: [Item] {
        var result = telegram.folders.map {
            Item(key: .folder($0.id), name: $0.name.text.text, icon: Self.symbol(for: $0.icon.name))
        }
        let all = Item(key: .main, name: L("全部"), icon: "bubble.left.and.bubble.right.fill")
        result.insert(all, at: min(max(telegram.mainListPosition, 0), result.count))
        return result
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                ForEach(items) { item in
                    Button {
                        selection = item.key
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: item.icon)
                                .font(.system(size: 22))
                                .frame(width: 34, height: 28)
                                .overlay(alignment: .topTrailing) {
                                    badge(for: item.key)
                                }
                            Text(item.name)
                                .font(.system(size: 10.5, weight: selection == item.key ? .semibold : .regular))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                        }
                        .frame(width: 64)
                        .foregroundStyle(selection == item.key ? Color.accentColor : .secondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(item.name)
                }
            }
            .padding(.vertical, 12)
        }
        .frame(width: 72)
        .background(.bar)
    }

    @ViewBuilder
    private func badge(for key: ChatListKey) -> some View {
        let n = telegram.unreadChats[key] ?? 0
        if n > 0 {
            Text(n > 99 ? "99+" : "\(n)")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(Capsule().fill(Color.gray))
                .offset(x: 8, y: -6)
        }
    }

    /// TDLib 資料夾圖示名稱 → SF Symbols
    static func symbol(for name: String) -> String {
        switch name {
        case "All": return "bubble.left.and.bubble.right.fill"
        case "Unread": return "envelope.badge.fill"
        case "Unmuted": return "bell.fill"
        case "Bots": return "cpu.fill"
        case "Channels": return "megaphone.fill"
        case "Groups": return "person.3.fill"
        case "Private": return "person.fill"
        case "Setup": return "list.bullet"
        case "Cat": return "cat.fill"
        case "Crown": return "crown.fill"
        case "Favorite": return "star.fill"
        case "Flower": return "camera.macro"
        case "Game": return "gamecontroller.fill"
        case "Home": return "house.fill"
        case "Love": return "heart.fill"
        case "Mask": return "theatermasks.fill"
        case "Party": return "party.popper.fill"
        case "Sport": return "sportscourt.fill"
        case "Study": return "graduationcap.fill"
        case "Trade": return "chart.line.uptrend.xyaxis"
        case "Travel": return "airplane"
        case "Work": return "briefcase.fill"
        case "Airplane": return "airplane"
        case "Book": return "book.fill"
        case "Light": return "lightbulb.fill"
        case "Like": return "hand.thumbsup.fill"
        case "Money": return "dollarsign.circle.fill"
        case "Note": return "music.note"
        case "Palette": return "paintpalette.fill"
        default: return "folder.fill" // Custom 等
        }
    }
}

private struct ArchiveRow: View {
    let count: Int
    let unread: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "archivebox.fill")
                .font(.system(size: 18))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.gray.gradient))
            VStack(alignment: .leading, spacing: 2) {
                Text(L("封存的聊天")).font(.headline)
                Text(L("%d 個聊天", count)).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if unread > 0 {
                Text("\(unread)")
                    .font(.caption2.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Color.gray))
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

private struct ChatRow: View {
    let chat: ChatItem
    /// 跟自己的聊天：顯示書籤圖示與「儲存的訊息」，跟官方 App 一樣
    let isSaved: Bool
    let pinned: Bool
    /// 最後一則是自己發的才有：時間前顯示 ✓ / ✓✓
    let status: OutgoingStatus?
    /// B2：靜音（未讀數變灰、名稱旁顯示靜音圖示）
    let muted: Bool
    /// A10：有人正在輸入時取代預覽文字
    let typing: String?
    /// A10：私聊對象上線中（頭像右下角綠點）
    let online: Bool
    /// A9：有草稿且不是目前開著的聊天
    let showDraft: Bool

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if isSaved {
                    SavedMessagesAvatar(size: 44)
                } else {
                    Avatar(
                        title: chat.title, id: chat.id,
                        photo: chat.photo?.small, minithumbnail: chat.photo?.minithumbnail, size: 44
                    )
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if online {
                    Circle().fill(Color.green)
                        .frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(isSaved ? L("儲存的訊息") : chat.title).font(.headline).lineLimit(1)
                    if muted {
                        Image(systemName: "speaker.slash.fill").font(.caption2).foregroundStyle(.tertiary)
                    }
                    if pinned {
                        Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let status {
                        StatusTicks(status: status, color: .green)
                    }
                    if let m = chat.lastMessage {
                        Text(m.dateValue, format: Self.timeFormat(for: m.dateValue))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 4) {
                    preview
                    Spacer()
                    if chat.unreadMentionCount > 0 {
                        // 有人 @我：藍色 @ 標記（就算聊天靜音也顯示）
                        Text("@")
                            .font(.caption.bold()).foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(Color.accentColor))
                    }
                    if chat.unreadCount > 0 {
                        Text(chat.unreadCount > 999 ? "999+" : "\(chat.unreadCount)")
                            .font(.caption2.bold()).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(muted ? AnyShapeStyle(Color.gray) : AnyShapeStyle(.tint)))
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    /// 預覽：正在輸入 > 草稿 > 最後一則訊息
    @ViewBuilder
    private var preview: some View {
        if let typing {
            Text(typing).font(.subheadline).foregroundStyle(.tint).lineLimit(1)
        } else if showDraft {
            (Text(L("草稿：")).foregroundStyle(.red) + Text(chat.draftText).foregroundStyle(.secondary))
                .font(.subheadline).lineLimit(1)
        } else {
            Text(chat.lastMessage?.content.previewText ?? "")
                .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    static func timeFormat(for date: Foundation.Date) -> Foundation.Date.FormatStyle {
        Calendar.current.isDateInToday(date)
            ? .dateTime.hour().minute()
            : .dateTime.month(.defaultDigits).day()
    }
}
