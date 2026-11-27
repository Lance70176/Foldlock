import AppKit
import SwiftUI
import TDLibKit

/// B3 群組／頻道資訊面板：頭像、名稱、人數、通知開關、搜尋、退出、簡介、連結、成員列表
struct GroupInfoView: View {
    @EnvironmentObject private var telegram: TelegramService
    @Environment(\.dismiss) private var dismiss
    let chatId: Int64
    /// 「搜尋」按鈕：關掉面板後打開聊天內搜尋
    var onSearch: () -> Void = {}

    @State private var info: GroupInfo?
    @State private var members: [ChatMember] = []
    @State private var query = ""
    @State private var loadingMembers = false
    @State private var copied: String?
    @State private var confirmLeave = false
    @State private var profileUser: ChatView.ProfileTarget?
    /// 我能任命管理員（擁有者，或有「新增管理員」權限）
    @State private var canManageAdmins = false
    @State private var showAdmins = false
    /// 改了管理員 → 成員列表重抓（角色標籤）
    @State private var membersVersion = 0

    private var chat: ChatItem? { telegram.chats[chatId] }
    private var isChannel: Bool { info?.isChannel ?? chat.map { telegram.isChannel($0) } ?? false }
    private var muted: Bool { chat.map { telegram.isMuted($0) } ?? false }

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

                if let chat {
                    Avatar(title: chat.title, id: chat.id, photo: chat.photo?.big ?? chat.photo?.small,
                           minithumbnail: chat.photo?.minithumbnail, size: 110)
                    VStack(spacing: 3) {
                        Text(chat.title).font(.title2.bold()).multilineTextAlignment(.center)
                        Text(countText).font(.callout).foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 10) {
                    actionButton(muted ? L("開啟通知") : L("關閉通知"), muted ? "bell.fill" : "bell.slash.fill") {
                        Task { await telegram.setMute(chatId, seconds: muted ? 0 : Int(Int32.max)) }
                    }
                    actionButton(L("搜尋"), "magnifyingglass") {
                        dismiss()
                        onSearch()
                    }
                    actionButton(isChannel ? L("退出頻道") : L("退出群組"), "rectangle.portrait.and.arrow.right", tint: .red) {
                        confirmLeave = true
                    }
                }

                infoCard

                if canManageAdmins { adminsCard }

                if !isChannel || info?.canGetMembers == true {
                    membersCard
                }

                if let copied {
                    Text(L("已拷貝 %@", copied)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(20)
        }
        .frame(width: 420, height: 640)
        .task {
            telegram.loadMemberCount(chatId: chatId)
            info = await telegram.groupInfo(chatId: chatId)
            canManageAdmins = await telegram.canManageAdmins(chatId: chatId)
        }
        .sheet(isPresented: $showAdmins) {
            AdminsView(chatId: chatId) {
                membersVersion += 1
                Task { info = await telegram.groupInfo(chatId: chatId) }
            }
            .environmentObject(telegram)
        }
        .task(id: "\(query)#\(membersVersion)") {
            // 打字時稍等一下再搜尋，避免每個字都打一次 API
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            loadingMembers = true
            members = await telegram.chatMembers(chatId: chatId, query: query)
            loadingMembers = false
        }
        .confirmationDialog(isChannel ? L("退出這個頻道？") : L("退出這個群組？"),
                            isPresented: $confirmLeave, titleVisibility: .visible) {
            Button(isChannel ? L("退出頻道") : L("退出群組"), role: .destructive) {
                dismiss()
                Task { await telegram.leaveOrDelete(chatId, revoke: false) }
            }
            Button(L("取消"), role: .cancel) {}
        }
        .sheet(item: $profileUser) { target in
            UserProfileView(userId: target.id)
        }
    }

    private var countText: String {
        guard let info else { return chat.map { telegram.subtitle(chatId: $0.id) } ?? "" }
        let n = isChannel ? L("%d 位訂閱者", info.memberCount) : L("%d 位成員", info.memberCount)
        return info.adminCount > 0 ? n + " · " + L("%d 位管理員", info.adminCount) : n
    }

    // MARK: - 簡介與連結

    @ViewBuilder
    private var infoCard: some View {
        let rows = infoRows
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    if i > 0 { Divider().padding(.leading, 14) }
                    row
                }
            }
            .background(RoundedRectangle(cornerRadius: 14).fill(.background.secondary))
        }
    }

    private var infoRows: [AnyView] {
        guard let info else { return [] }
        var rows: [AnyView] = []
        if !info.description.isEmpty {
            rows.append(AnyView(
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("簡介")).font(.caption).foregroundStyle(.tint)
                    Text(info.description).textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            ))
        }
        if let u = info.username {
            rows.append(AnyView(linkRow(L("公開連結"), "https://t.me/\(u)")))
        }
        if let link = info.inviteLink, !link.isEmpty {
            rows.append(AnyView(linkRow(L("邀請連結"), link)))
        }
        return rows
    }

    private func linkRow(_ label: String, _ value: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.caption).foregroundStyle(.tint)
                Text(value).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button { copy(value) } label: {
                Image(systemName: "doc.on.doc").foregroundStyle(.tint)
            }
            .buttonStyle(.plain)
            .help(L("拷貝"))
        }
        .padding(14)
    }

    // MARK: - 管理員

    private var adminsCard: some View {
        Button { showAdmins = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.shield.fill")
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 6).fill(.green))
                Text(L("管理員"))
                Spacer()
                if let n = info?.adminCount, n > 0 {
                    Text("\(n)").foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: 14).fill(.background.secondary))
    }

    // MARK: - 成員

    private var membersCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("成員")).font(.caption.bold()).foregroundStyle(.tint)
                if loadingMembers { ProgressView().controlSize(.mini) }
                Spacer()
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 6)

            if info?.canGetMembers == false {
                Text(L("這個群組隱藏了成員列表。"))
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(.horizontal, 14).padding(.bottom, 12)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(L("搜尋成員"), text: $query).textFieldStyle(.plain)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.6)))
                .padding(.horizontal, 14).padding(.bottom, 6)

                if members.isEmpty && !loadingMembers {
                    Text(query.isEmpty ? L("沒有可顯示的成員。") : L("找不到符合的成員。"))
                        .font(.callout).foregroundStyle(.secondary)
                        .padding(.horizontal, 14).padding(.bottom, 12)
                }
                LazyVStack(spacing: 0) {
                    ForEach(members, id: \.memberId) { m in
                        MemberRow(member: m) {
                            if case .messageSenderUser(let u) = m.memberId { profileUser = ChatView.ProfileTarget(id: u.userId) }
                        }
                    }
                }
                if let info, members.count >= 200, info.memberCount > members.count, query.isEmpty {
                    Text(L("只顯示前 %d 位，請用搜尋找其他成員。", members.count))
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                }
            }
        }
        .padding(.bottom, 6)
        .background(RoundedRectangle(cornerRadius: 14).fill(.background.secondary))
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        copied = s
    }

    private func actionButton(_ title: String, _ icon: String, tint: Color? = nil,
                              _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18))
                Text(title).font(.caption).lineLimit(1)
            }
            .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.tint))
            .frame(width: 110, height: 56)
            .background(RoundedRectangle(cornerRadius: 12).fill(.background.secondary))
        }
        .buttonStyle(.plain)
    }
}

/// 成員列：頭像、名稱、上線狀態、擁有者／管理員標籤
private struct MemberRow: View {
    @EnvironmentObject private var telegram: TelegramService
    let member: ChatMember
    let onTap: () -> Void

    private var userId: Int64? {
        if case .messageSenderUser(let u) = member.memberId { return u.userId }
        return nil
    }

    private var name: String {
        switch member.memberId {
        case .messageSenderUser(let u):
            guard let user = telegram.users[u.userId] else { return "…" }
            let n = [user.firstName, user.lastName].filter { !$0.isEmpty }.joined(separator: " ")
            return n.isEmpty ? L("已刪除的帳號") : n
        case .messageSenderChat(let c):
            return telegram.chats[c.chatId]?.title ?? "…"
        }
    }

    private var role: String? {
        if !member.tag.isEmpty { return member.tag }
        switch member.status {
        case .chatMemberStatusCreator: return L("擁有者")
        case .chatMemberStatusAdministrator: return L("管理員")
        default: return nil
        }
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                avatar
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).lineLimit(1)
                    if let userId {
                        Text(telegram.statusText(userId: userId)).font(.caption)
                            .foregroundStyle(telegram.userStatus[userId].map { if case .userStatusOnline = $0 { return true }; return false } == true
                                             ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            .lineLimit(1)
                    }
                }
                Spacer()
                if let role {
                    Text(role).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task {
            if let userId, telegram.users[userId] == nil { await telegram.loadUser(userId) }
        }
    }

    @ViewBuilder
    private var avatar: some View {
        switch member.memberId {
        case .messageSenderUser(let u):
            let user = telegram.users[u.userId]
            Avatar(title: name, id: u.userId, photo: user?.profilePhoto?.small,
                   minithumbnail: user?.profilePhoto?.minithumbnail, size: 34)
        case .messageSenderChat(let c):
            let ch = telegram.chats[c.chatId]
            Avatar(title: name, id: c.chatId, photo: ch?.photo?.small, minithumbnail: ch?.photo?.minithumbnail, size: 34)
        }
    }
}
