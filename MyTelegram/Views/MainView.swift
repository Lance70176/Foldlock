import SwiftUI

struct MainView: View {
    @EnvironmentObject private var telegram: TelegramService
    @State private var selection: Int64?
    @State private var search = ""

    private var visibleChats: [ChatItem] {
        let all = telegram.sortedChats
        guard !search.isEmpty else { return all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationSplitView {
            List(visibleChats, selection: $selection) { chat in
                ChatRow(
                    chat: chat,
                    status: chat.lastMessage.flatMap { telegram.outgoingStatus(of: $0) }
                )
                .tag(chat.id)
            }
            .searchable(text: $search, placement: .sidebar, prompt: "搜尋聊天")
            .navigationSplitViewColumnWidth(min: 260, ideal: 300)
            .toolbar {
                ToolbarItem {
                    Menu {
                        if let me = telegram.me {
                            Text("\(me.firstName) \(me.lastName)")
                        }
                        Button("登出此裝置", role: .destructive) {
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
                Text("選擇一個聊天開始傳訊息")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct ChatRow: View {
    let chat: ChatItem
    /// 最後一則是自己發的才有：時間前顯示 ✓ / ✓✓
    let status: OutgoingStatus?

    var body: some View {
        HStack(spacing: 10) {
            Avatar(title: chat.title, id: chat.id)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(chat.title).font(.headline).lineLimit(1)
                    if chat.isPinned {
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
                HStack {
                    Text(chat.lastMessage?.content.previewText ?? "")
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    if chat.unreadCount > 0 {
                        Text("\(chat.unreadCount)")
                            .font(.caption2.bold()).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(.tint))
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    static func timeFormat(for date: Date) -> Date.FormatStyle {
        Calendar.current.isDateInToday(date)
            ? .dateTime.hour().minute()
            : .dateTime.month(.defaultDigits).day()
    }
}

struct Avatar: View {
    let title: String
    let id: Int64

    private static let palette: [Color] = [.red, .orange, .green, .teal, .blue, .indigo, .purple, .pink]

    var body: some View {
        Circle()
            .fill(Self.palette[Int(UInt64(bitPattern: id) % UInt64(Self.palette.count))].gradient)
            .frame(width: 40, height: 40)
            .overlay(
                Text(String(title.first ?? "?")).font(.headline).foregroundStyle(.white)
            )
    }
}
