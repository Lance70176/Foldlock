import Foundation
import TDLibKit

/// 群組管理員：列出、新增、移除
extension TelegramService {
    /// 我在這個群組能不能任命／移除管理員（擁有者，或有「新增管理員」權限的管理員）
    func canManageAdmins(chatId: Int64) async -> Bool {
        guard let me else { return false }
        guard let m = try? await client.getChatMember(chatId: chatId, memberId: .messageSenderUser(MessageSenderUser(userId: me.id)))
        else { return false }
        switch m.status {
        case .chatMemberStatusCreator: return true
        case .chatMemberStatusAdministrator(let a): return a.rights.canPromoteMembers
        default: return false
        }
    }

    /// 管理員列表：擁有者排最前面
    func chatAdmins(chatId: Int64) async -> [ChatMember] {
        let r = try? await client.searchChatMembers(
            chatId: chatId, filter: .chatMembersFilterAdministrators, limit: 200, query: "")
        let list = r?.members ?? []
        for m in list {
            if case .messageSenderUser(let u) = m.memberId, users[u.userId] == nil { await loadUser(u.userId) }
            if m.inviterUserId != 0, users[m.inviterUserId] == nil { await loadUser(m.inviterUserId) }
        }
        return list.sorted { a, b in
            func isCreator(_ m: ChatMember) -> Bool {
                if case .chatMemberStatusCreator = m.status { return true }
                return false
            }
            if isCreator(a) != isCreator(b) { return isCreator(a) }
            return a.joinedChatDate < b.joinedChatDate
        }
    }

    /// 新管理員的預設權限（跟官方 App 新增管理員時的預設一樣：不含「新增管理員」、不匿名）
    static let defaultAdminRights = ChatAdministratorRights(
        canChangeInfo: true,
        canDeleteMessages: true,
        canDeleteStories: true,
        canEditMessages: false,
        canEditStories: true,
        canInviteUsers: true,
        canManageChat: true,
        canManageDirectMessages: false,
        canManageTags: true,
        canManageTopics: true,
        canManageVideoChats: true,
        canPinMessages: true,
        canPostMessages: false,
        canPostStories: true,
        canPromoteMembers: false,
        canRestrictMembers: true,
        canSendWelcomeMessages: false,
        isAnonymous: false
    )

    /// 任命管理員；成功回傳 true
    func promoteAdmin(chatId: Int64, userId: Int64) async -> Bool {
        do {
            _ = try await client.setChatMemberStatus(
                chatId: chatId,
                memberId: .messageSenderUser(MessageSenderUser(userId: userId)),
                status: .chatMemberStatusAdministrator(
                    ChatMemberStatusAdministrator(canBeEdited: true, rights: Self.defaultAdminRights))
            )
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// 取消管理員（變回一般成員）；成功回傳 true
    func demoteAdmin(chatId: Int64, userId: Int64) async -> Bool {
        do {
            _ = try await client.setChatMemberStatus(
                chatId: chatId,
                memberId: .messageSenderUser(MessageSenderUser(userId: userId)),
                status: .chatMemberStatusMember(ChatMemberStatusMember(memberUntilDate: 0))
            )
            return true
        } catch {
            report(error)
            return false
        }
    }
}
