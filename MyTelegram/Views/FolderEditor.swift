import SwiftUI
import TDLibKit

/// TDLib 資料夾圖示名稱 ↔ SF Symbols（左側資料夾欄與編輯畫面共用）
enum FolderIcons {
    static let selectable = [
        "Custom", "Private", "Groups", "Channels", "Bots", "Unread", "Unmuted", "Favorite", "Love",
        "Work", "Home", "Study", "Trade", "Money", "Game", "Sport", "Travel", "Airplane", "Book",
        "Light", "Like", "Note", "Palette", "Party", "Mask", "Crown", "Cat", "Flower", "Setup",
    ]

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
        case "Travel", "Airplane": return "airplane"
        case "Work": return "briefcase.fill"
        case "Book": return "book.fill"
        case "Light": return "lightbulb.fill"
        case "Like": return "hand.thumbsup.fill"
        case "Money": return "dollarsign.circle.fill"
        case "Note": return "music.note"
        case "Palette": return "paintpalette.fill"
        default: return "folder.fill"
        }
    }
}

/// 要編輯哪個資料夾：id 為 nil = 新增；preselect = 新增時先勾好的聊天
struct FolderEditTarget: Identifiable {
    let folderId: Int?
    var preselect: Int64? = nil
    var id: String { "\(folderId ?? -1)-\(preselect ?? 0)" }
}

/// 新增／編輯資料夾：名稱、圖示、自動包含的類型、排除條件、手動加入的聊天
struct FolderEditor: View {
    @EnvironmentObject private var telegram: TelegramService
    @Environment(\.dismiss) private var dismiss
    let target: FolderEditTarget

    @State private var draft = FolderDraft()
    @State private var loaded = false
    @State private var saving = false
    @State private var pickingChats = false
    @State private var confirmDelete = false

    private var isNew: Bool { target.folderId == nil }

    var body: some View {
        VStack(spacing: 0) {
            Text(isNew ? L("新增資料夾") : L("編輯資料夾")).font(.headline).padding(.top, 16)

            Form {
                Section {
                    TextField(L("資料夾名稱"), text: $draft.name)
                    iconPicker
                }

                Section {
                    Toggle(L("聯絡人"), isOn: $draft.includeContacts)
                    Toggle(L("非聯絡人"), isOn: $draft.includeNonContacts)
                    Toggle(L("群組"), isOn: $draft.includeGroups)
                    Toggle(L("頻道"), isOn: $draft.includeChannels)
                    Toggle(L("機器人"), isOn: $draft.includeBots)
                } header: {
                    Text(L("自動包含的聊天類型"))
                }

                Section {
                    Toggle(L("已靜音的"), isOn: $draft.excludeMuted)
                    Toggle(L("已讀的"), isOn: $draft.excludeRead)
                    Toggle(L("已封存的"), isOn: $draft.excludeArchived)
                } header: {
                    Text(L("排除"))
                }

                Section {
                    ForEach(draft.includedChatIds, id: \.self) { id in
                        HStack(spacing: 8) {
                            chatLabel(id)
                            Spacer()
                            Button { draft.includedChatIds.removeAll { $0 == id } } label: {
                                Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    Button { pickingChats = true } label: {
                        Label(L("加入聊天…"), systemImage: "plus.circle")
                    }
                } header: {
                    Text(L("手動加入的聊天（%d）", draft.includedChatIds.count))
                } footer: {
                    if !draft.isValid, loaded {
                        Text(L("請輸入名稱，並至少選一種類型或加入一個聊天。"))
                            .font(.caption).foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                if !isNew {
                    Button(L("刪除資料夾"), role: .destructive) { confirmDelete = true }
                }
                Spacer()
                Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("儲存")) { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!draft.isValid || saving)
            }
            .padding(16)
        }
        .frame(width: 460, height: 640)
        .overlay { if !loaded { ProgressView() } }
        .sheet(isPresented: $pickingChats) {
            ChatMultiPicker(selected: $draft.includedChatIds)
        }
        .confirmationDialog(L("刪除資料夾「%@」？", draft.name), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(L("刪除"), role: .destructive) {
                if let id = target.folderId { Task { await telegram.deleteFolder(id) } }
                dismiss()
            }
            Text(L("聊天本身不會被刪除。"))
        }
        .task {
            if let id = target.folderId, let d = await telegram.loadFolder(id) {
                draft = d
            }
            if let c = target.preselect, !draft.includedChatIds.contains(c) {
                draft.includedChatIds.append(c)
            }
            loaded = true
        }
    }

    private var iconPicker: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 6), count: 10), spacing: 6) {
            ForEach(FolderIcons.selectable, id: \.self) { name in
                Button { draft.icon = name } label: {
                    Image(systemName: FolderIcons.symbol(for: name))
                        .font(.system(size: 15))
                        .frame(width: 32, height: 32)
                        .background(RoundedRectangle(cornerRadius: 7)
                            .fill(draft.icon == name ? AccentTheme.current.color.opacity(0.25) : .clear))
                        .foregroundStyle(draft.icon == name ? AccentTheme.current.color : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func chatLabel(_ id: Int64) -> some View {
        let chat = telegram.chats[id]
        let title = telegram.isSavedMessages(id) ? L("儲存的訊息") : (chat?.title ?? "…")
        HStack(spacing: 8) {
            if telegram.isSavedMessages(id) {
                SavedMessagesAvatar(size: 24)
            } else {
                Avatar(title: title, id: id, photo: chat?.photo?.small, minithumbnail: chat?.photo?.minithumbnail, size: 24)
            }
            Text(title).lineLimit(1)
        }
    }

    private func save() {
        saving = true
        Task {
            if await telegram.saveFolder(id: target.folderId, draft) { dismiss() }
            saving = false
        }
    }
}

/// 一次勾選多個聊天（加入資料夾用）
struct ChatMultiPicker: View {
    @EnvironmentObject private var telegram: TelegramService
    @Environment(\.dismiss) private var dismiss
    @Binding var selected: [Int64]
    @State private var search = ""

    private var chats: [ChatItem] {
        let all = telegram.sortedChats(in: .main) + telegram.sortedChats(in: .archive)
        guard !search.isEmpty else { return all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("選擇聊天（已選 %d）", selected.count)).font(.headline)
                Spacer()
                Button(L("完成")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(14)
            TextField(L("搜尋聊天"), text: $search)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 14).padding(.bottom, 8)
            List(chats) { chat in
                let on = selected.contains(chat.id)
                Button {
                    if on { selected.removeAll { $0 == chat.id } } else { selected.append(chat.id) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(on ? AccentTheme.current.color : .secondary)
                        if telegram.isSavedMessages(chat.id) {
                            SavedMessagesAvatar(size: 28)
                        } else {
                            Avatar(title: chat.title, id: chat.id, photo: chat.photo?.small,
                                   minithumbnail: chat.photo?.minithumbnail, size: 28)
                        }
                        Text(telegram.isSavedMessages(chat.id) ? L("儲存的訊息") : chat.title).lineLimit(1)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: 400, height: 540)
    }
}
