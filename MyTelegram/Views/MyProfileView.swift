import AppKit
import SwiftUI
import TDLibKit

/// 我的資料（官方設定頁上方那塊）：頭像、名字、電話、用戶名稱、個人簡介，都可以修改
struct MyProfileView: View {
    @EnvironmentObject private var telegram: TelegramService
    @Environment(\.dismiss) private var dismiss

    @State private var first = ""
    @State private var last = ""
    @State private var bio = ""
    @State private var username = ""
    /// 載入時的值：只送出有改的欄位
    @State private var original = (first: "", last: "", bio: "", username: "")
    @State private var loaded = false
    @State private var check: TelegramService.UsernameCheck?
    @State private var saving = false
    @State private var copied: String?
    @State private var confirmDeletePhoto = false

    private var me: User? { telegram.me }
    private var trimmedFirst: String { first.trimmingCharacters(in: .whitespaces) }
    private var trimmedLast: String { last.trimmingCharacters(in: .whitespaces) }
    private var trimmedUsername: String {
        username.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "@"))
    }

    private var nameChanged: Bool { trimmedFirst != original.first || trimmedLast != original.last }
    private var bioChanged: Bool { bio != original.bio }
    private var usernameChanged: Bool { trimmedUsername != original.username }
    private var hasChanges: Bool { nameChanged || bioChanged || usernameChanged }

    private var usernameOK: Bool {
        !usernameChanged || trimmedUsername.isEmpty || check == .ok
    }

    private var canSave: Bool {
        loaded && hasChanges && !saving && !trimmedFirst.isEmpty && bio.count <= telegram.bioLimit && usernameOK
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 14) {
                    header
                    fieldsCard
                    bioCard
                    usernameCard
                    if let copied {
                        Text(L("已拷貝 %@", copied)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(20)
            }
            Divider()
            HStack {
                Spacer()
                Button(L("取消")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("儲存")) { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .padding(14)
        }
        .frame(width: 420, height: 640)
        .task {
            let f = me?.firstName ?? "", l = me?.lastName ?? ""
            let u = me?.usernames?.editableUsername ?? ""
            let b = await telegram.myBio()
            first = f; last = l; username = u; bio = b
            original = (f, l, b, u)
            loaded = true
        }
        .task(id: trimmedUsername) {
            check = nil
            guard loaded, usernameChanged, !trimmedUsername.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            check = await telegram.checkMyUsername(trimmedUsername)
        }
        .task(id: me?.profilePhoto?.big.id) {
            telegram.download(me?.profilePhoto?.big, priority: 1)
        }
        .confirmationDialog(L("移除目前的頭像？"), isPresented: $confirmDeletePhoto, titleVisibility: .visible) {
            Button(L("移除"), role: .destructive) { Task { await telegram.deleteMyPhoto() } }
            Button(L("取消"), role: .cancel) {}
        }
    }

    // MARK: - 頭像、名字、電話

    private var header: some View {
        VStack(spacing: 10) {
            if let me {
                let name = [me.firstName, me.lastName].filter { !$0.isEmpty }.joined(separator: " ")
                Avatar(title: name, id: me.id, photo: me.profilePhoto?.big ?? me.profilePhoto?.small,
                       minithumbnail: me.profilePhoto?.minithumbnail, size: 110)
                    .onTapGesture { pickPhoto() }
                    .help(L("更換頭像"))
                HStack(spacing: 8) {
                    Button { pickPhoto() } label: { Label(L("更換頭像…"), systemImage: "camera") }
                    if me.profilePhoto != nil {
                        Button(role: .destructive) { confirmDeletePhoto = true } label: {
                            Label(L("移除"), systemImage: "trash")
                        }
                    }
                }
                .controlSize(.small)
                VStack(spacing: 3) {
                    Text(name).font(.title2.bold()).multilineTextAlignment(.center)
                    let phone = TelegramService.formatPhone(me.phoneNumber)
                    HStack(spacing: 6) {
                        if !phone.isEmpty {
                            Text(phone).onTapGesture { copy(phone) }
                        }
                        if let u = me.usernames?.activeUsernames.first {
                            Text("@\(u)").onTapGesture { copy("@\(u)") }
                        }
                    }
                    .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var fieldsCard: some View {
        card(L("名字")) {
            TextField(L("名字（必填）"), text: $first)
            Divider()
            TextField(L("姓氏（選填）"), text: $last)
        }
    }

    private var bioCard: some View {
        card(L("個人簡介"), footer: L("可以寫幾句關於自己的介紹，例如年齡、職業或城市。")) {
            ZStack(alignment: .bottomTrailing) {
                TextField(L("個人簡介"), text: $bio, axis: .vertical)
                    .lineLimit(2...5)
                    .padding(.trailing, 30)
                let left = telegram.bioLimit - bio.count
                Text("\(left)").font(.caption.monospacedDigit())
                    .foregroundStyle(left < 0 ? Color.red : Color.secondary)
            }
        }
    }

    private var usernameCard: some View {
        card(L("用戶名稱"), footer: usernameFooter) {
            HStack(spacing: 2) {
                Text("@").foregroundStyle(.secondary)
                TextField(L("用戶名稱"), text: $username)
                if let u = me?.usernames?.activeUsernames.first, !usernameChanged {
                    Button { copy("https://t.me/\(u)") } label: { Image(systemName: "link") }
                        .buttonStyle(.borderless)
                        .help(L("拷貝連結"))
                }
            }
        }
    }

    private var usernameFooter: String {
        if usernameChanged && !trimmedUsername.isEmpty {
            switch check {
            case nil: return L("檢查中…")
            case .ok: return L("@%@ 可以使用。", trimmedUsername)
            case .invalid: return L("用戶名稱只能用 a–z、0–9 和底線，至少 5 個字元。")
            case .occupied: return L("這個用戶名稱已經有人使用了。")
            case .purchasable: return L("這個用戶名稱需要在 Fragment 購買。")
            case .unavailable: return L("這個用戶名稱無法使用。")
            }
        }
        return L("設定用戶名稱後，別人不需要你的電話號碼也能用 t.me/用戶名稱 找到你。")
    }

    @ViewBuilder
    private func card<Content: View>(_ title: String, footer: String? = nil, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.bold()).foregroundStyle(.tint).padding(.leading, 4)
            VStack(alignment: .leading, spacing: 8) { content() }
                .textFieldStyle(.plain)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(.background.secondary))
            if let footer {
                Text(footer).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 動作

    private func pickPhoto() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            Task { await telegram.setMyPhoto(url) }
        }
    }

    private func save() {
        saving = true
        Task {
            var ok = true
            if nameChanged { ok = await telegram.setMyName(first: trimmedFirst, last: trimmedLast) && ok }
            if bioChanged { ok = await telegram.setMyBio(bio) && ok }
            if usernameChanged { ok = await telegram.setMyUsername(trimmedUsername) && ok }
            saving = false
            if ok { dismiss() }
        }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        copied = s
    }
}
