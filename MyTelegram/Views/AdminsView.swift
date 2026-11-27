import SwiftUI
import TDLibKit

/// 群組管理員：擁有者、由誰任命；可新增（從成員挑）或移除
struct AdminsView: View {
    @EnvironmentObject private var telegram: TelegramService
    @Environment(\.dismiss) private var dismiss
    let chatId: Int64
    /// 改了管理員之後通知外層重新整理（人數、成員標籤）
    var onChanged: () -> Void = {}

    @State private var admins: [ChatMember] = []
    @State private var loading = true
    @State private var picking = false
    @State private var candidates: [ChatMember] = []
    @State private var query = ""
    @State private var busy: Int64?
    @State private var confirmRemove: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if picking {
                    Button { picking = false; query = "" } label: {
                        Label(L("返回"), systemImage: "chevron.left")
                    }
                    .buttonStyle(.plain).foregroundStyle(.tint)
                }
                Spacer()
                Text(picking ? L("新增管理員") : L("管理員")).font(.headline)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(.quaternary))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }

            if picking { pickList } else { adminList }
        }
        .padding(20)
        .frame(width: 420, height: 560)
        .task { await reload() }
        .task(id: query) {
            guard picking else { return }
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            await loadCandidates()
        }
        .confirmationDialog(L("取消這位成員的管理員身分？"),
                            isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }),
                            titleVisibility: .visible) {
            Button(L("取消管理員"), role: .destructive) {
                if let id = confirmRemove { remove(id) }
            }
            Button(L("取消"), role: .cancel) {}
        }
    }

    // MARK: 管理員列表

    private var adminList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    picking = true
                    Task { await loadCandidates() }
                } label: {
                    HStack {
                        Image(systemName: "person.badge.plus")
                        Text(L("新增管理員"))
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                    .foregroundStyle(.tint)
                    .padding(14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(RoundedRectangle(cornerRadius: 12).fill(.background.secondary))
                Text(L("您可以新增管理員來幫助您管理群組")).font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                VStack(spacing: 0) {
                    if loading && admins.isEmpty {
                        ProgressView().padding(20).frame(maxWidth: .infinity)
                    }
                    ForEach(admins, id: \.memberId) { m in
                        adminRow(m)
                        if m.memberId != admins.last?.memberId { Divider().padding(.leading, 58) }
                    }
                }
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 12).fill(.background.secondary))
                .padding(.top, 8)
            }
        }
    }

    private func adminRow(_ m: ChatMember) -> some View {
        let uid = Self.userId(m)
        return HStack(spacing: 10) {
            avatar(m)
            VStack(alignment: .leading, spacing: 1) {
                Text(name(m)).lineLimit(1)
                Text(subtitle(m)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let uid, busy == uid {
                ProgressView().controlSize(.small)
            } else if canRemove(m), let uid {
                Button(L("移除")) { confirmRemove = uid }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
    }

    private func subtitle(_ m: ChatMember) -> String {
        if case .chatMemberStatusCreator = m.status { return L("擁有者") }
        if m.inviterUserId != 0 { return L("由 %@ 任命", telegram.userDisplayName(m.inviterUserId)) }
        return L("管理員")
    }

    /// TDLib 說可以編輯的管理員才能移除（擁有者、別人任命而我沒權限動的都不行）
    private func canRemove(_ m: ChatMember) -> Bool {
        if case .chatMemberStatusAdministrator(let a) = m.status { return a.canBeEdited }
        return false
    }

    // MARK: 挑成員

    private var pickList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L("搜尋成員"), text: $query).textFieldStyle(.plain)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.6)))

            ScrollView {
                LazyVStack(spacing: 0) {
                    if candidates.isEmpty {
                        Text(query.isEmpty ? L("沒有可以設為管理員的成員。") : L("找不到符合的成員。"))
                            .font(.callout).foregroundStyle(.secondary).padding(14)
                    }
                    ForEach(candidates, id: \.memberId) { m in
                        Button {
                            if let uid = Self.userId(m) { add(uid) }
                        } label: {
                            HStack(spacing: 10) {
                                avatar(m)
                                Text(name(m)).lineLimit(1)
                                Spacer()
                                if let uid = Self.userId(m), busy == uid { ProgressView().controlSize(.small) }
                            }
                            .padding(.horizontal, 14).padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(busy != nil)
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 12).fill(.background.secondary))
            Text(L("新管理員可以管理訊息、成員、邀請連結與置頂，但不能再新增其他管理員。"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: 動作

    private func reload() async {
        loading = true
        admins = await telegram.chatAdmins(chatId: chatId)
        loading = false
    }

    /// 還不是管理員的成員（排除自己）
    private func loadCandidates() async {
        let all = await telegram.chatMembers(chatId: chatId, query: query)
        let adminIds = Set(admins.compactMap(Self.userId))
        candidates = all.filter { m in
            guard let uid = Self.userId(m) else { return false }
            return !adminIds.contains(uid) && uid != telegram.me?.id
        }
    }

    private func add(_ uid: Int64) {
        busy = uid
        Task {
            if await telegram.promoteAdmin(chatId: chatId, userId: uid) {
                await reload()
                picking = false
                query = ""
                onChanged()
            }
            busy = nil
        }
    }

    private func remove(_ uid: Int64) {
        busy = uid
        Task {
            if await telegram.demoteAdmin(chatId: chatId, userId: uid) {
                await reload()
                onChanged()
            }
            busy = nil
        }
    }

    // MARK: 顯示

    private static func userId(_ m: ChatMember) -> Int64? {
        if case .messageSenderUser(let u) = m.memberId { return u.userId }
        return nil
    }

    private func name(_ m: ChatMember) -> String {
        switch m.memberId {
        case .messageSenderUser(let u): return telegram.userDisplayName(u.userId)
        case .messageSenderChat(let c): return telegram.chats[c.chatId]?.title ?? "…"
        }
    }

    @ViewBuilder
    private func avatar(_ m: ChatMember) -> some View {
        switch m.memberId {
        case .messageSenderUser(let u):
            let user = telegram.users[u.userId]
            Avatar(title: name(m), id: u.userId, photo: user?.profilePhoto?.small,
                   minithumbnail: user?.profilePhoto?.minithumbnail, size: 34)
        case .messageSenderChat(let c):
            let ch = telegram.chats[c.chatId]
            Avatar(title: name(m), id: c.chatId, photo: ch?.photo?.small, minithumbnail: ch?.photo?.minithumbnail, size: 34)
        }
    }
}
