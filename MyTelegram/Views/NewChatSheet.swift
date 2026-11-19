import SwiftUI
import AppKit
import TDLibKit

/// 聊天列表上方「新增」選單的三種建立方式
enum NewChatKind: String, Identifiable {
    case group, secret, channel
    var id: String { rawValue }

    var title: String {
        switch self {
        case .group: return L("建立群組")
        case .secret: return L("建立秘密聊天")
        case .channel: return L("建立頻道")
        }
    }

    var symbol: String {
        switch self {
        case .group: return "person.2"
        case .secret: return "lock"
        case .channel: return "megaphone"
        }
    }
}

/// 建立群組／頻道／秘密聊天的表單
/// - 群組：名稱（必填）＋成員（可不選，之後再邀請）
/// - 頻道：名稱（必填）＋簡介＋訂閱者（可不選）
/// - 秘密聊天：點一位聯絡人就開始
struct NewChatSheet: View {
    @EnvironmentObject private var telegram: TelegramService
    @Environment(\.dismiss) private var dismiss
    let kind: NewChatKind

    @State private var title = ""
    @State private var about = ""
    @State private var photo: URL?
    @State private var contacts: [Int64] = []
    @State private var selected: [Int64] = []
    @State private var search = ""
    @State private var loaded = false
    @State private var creating = false

    private var filtered: [Int64] {
        let base = contacts.filter { id in
            // 秘密聊天不支援機器人，也不能跟自己
            guard kind == .secret else { return true }
            if id == telegram.me?.id { return false }
            if case .userTypeBot? = telegram.users[id]?.type { return false }
            return true
        }
        guard !search.isEmpty else { return base }
        return base.filter { id in
            telegram.userDisplayName(id).localizedCaseInsensitiveContains(search)
                || (telegram.users[id]?.usernames?.activeUsernames ?? []).contains { $0.localizedCaseInsensitiveContains(search) }
        }
    }

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(kind.title).font(.headline)
                Spacer()
            }
            .padding([.horizontal, .top], 16).padding(.bottom, 10)

            if kind != .secret { infoFields }

            TextField(kind == .secret ? L("搜尋聯絡人") : L("搜尋聯絡人以加入"), text: $search)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 16).padding(.vertical, 8)

            if kind != .secret {
                HStack {
                    Text(kind == .channel ? L("訂閱者（已選 %d，可不選）", selected.count)
                                          : L("成員（已選 %d，可不選）", selected.count))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 16)
            }

            contactList

            HStack {
                Spacer()
                Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                if kind != .secret {
                    Button(L("建立")) { create() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(trimmedTitle.isEmpty || creating)
                }
            }
            .padding(16)
        }
        .frame(width: 420, height: kind == .secret ? 520 : 620)
        .overlay { if creating { ProgressView() } }
        .task {
            contacts = await telegram.loadContacts()
            loaded = true
        }
    }

    private var infoFields: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: pickPhoto) {
                ZStack {
                    Circle().fill(AccentTheme.current.color.opacity(0.18))
                    if let photo, let img = NSImage(contentsOf: photo) {
                        Image(nsImage: img).resizable().scaledToFill()
                    } else {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(AccentTheme.current.color)
                    }
                }
                .frame(width: 56, height: 56)
                .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help(L("設定頭像"))
            .contextMenu {
                if photo != nil { Button(L("移除頭像")) { photo = nil } }
            }

            VStack(spacing: 8) {
                TextField(kind == .channel ? L("頻道名稱") : L("群組名稱"), text: $title)
                    .textFieldStyle(.roundedBorder)
                if kind == .channel {
                    TextField(L("簡介（選填）"), text: $about, axis: .vertical)
                        .lineLimit(2...4)
                        .textFieldStyle(.roundedBorder)
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private var contactList: some View {
        List(filtered, id: \.self) { id in
            let on = selected.contains(id)
            Button {
                if kind == .secret {
                    dismiss()
                    Task { await telegram.startSecretChat(with: id) }
                } else if on {
                    selected.removeAll { $0 == id }
                } else {
                    selected.append(id)
                }
            } label: {
                HStack(spacing: 10) {
                    if kind != .secret {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(on ? AccentTheme.current.color : .secondary)
                    }
                    let u = telegram.users[id]
                    Avatar(title: telegram.userDisplayName(id), id: id,
                           photo: u?.profilePhoto?.small, minithumbnail: u?.profilePhoto?.minithumbnail, size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(telegram.userDisplayName(id)).lineLimit(1)
                        if let un = u?.usernames?.activeUsernames.first {
                            Text("@\(un)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .overlay {
            if !loaded {
                ProgressView()
            } else if filtered.isEmpty {
                Text(contacts.isEmpty ? L("沒有聯絡人") : L("找不到符合的聯絡人"))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func pickPhoto() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { photo = url }
    }

    private func create() {
        creating = true
        Task {
            let ok: Bool
            switch kind {
            case .group:
                ok = await telegram.createGroup(title: trimmedTitle, userIds: selected, photo: photo)
            case .channel:
                ok = await telegram.createChannel(
                    title: trimmedTitle, description: about.trimmingCharacters(in: .whitespacesAndNewlines),
                    userIds: selected, photo: photo)
            case .secret:
                ok = true
            }
            creating = false
            if ok { dismiss() }
        }
    }
}
