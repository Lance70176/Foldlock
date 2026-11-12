import Foundation
import TDLibKit

/// B3 群組／頻道資訊面板用的資料
struct GroupInfo {
    var description = ""
    var username: String?
    var inviteLink: String?
    var memberCount = 0
    var adminCount = 0
    /// 能不能列出成員（頻道一般成員、隱藏成員的群組不行）
    var canGetMembers = true
    var isChannel = false
}

extension TelegramService {
    func groupInfo(chatId: Int64) async -> GroupInfo? {
        switch chats[chatId]?.type {
        case .chatTypeBasicGroup(let g)?:
            guard let full = try? await client.getBasicGroupFullInfo(basicGroupId: g.basicGroupId) else { return nil }
            let bg = try? await client.getBasicGroup(basicGroupId: g.basicGroupId)
            var info = GroupInfo()
            info.description = full.description
            info.inviteLink = full.inviteLink?.inviteLink
            info.memberCount = bg?.memberCount ?? full.members.count
            info.adminCount = full.members.filter { Self.isAdmin($0.status) }.count
            return info
        case .chatTypeSupergroup(let g)?:
            guard let full = try? await client.getSupergroupFullInfo(supergroupId: g.supergroupId) else { return nil }
            let sg = try? await client.getSupergroup(supergroupId: g.supergroupId)
            var info = GroupInfo()
            info.description = full.description
            info.username = sg?.usernames?.activeUsernames.first
            info.inviteLink = full.inviteLink?.inviteLink
            info.memberCount = full.memberCount > 0 ? full.memberCount : (sg?.memberCount ?? 0)
            info.adminCount = full.administratorCount
            info.canGetMembers = full.canGetMembers && !full.hasHiddenMembers
            info.isChannel = g.isChannel
            return info
        default:
            return nil
        }
    }

    /// 成員列表（最多 200 人；有關鍵字時在伺服器端搜尋）
    func chatMembers(chatId: Int64, query: String) async -> [ChatMember] {
        let r = try? await client.searchChatMembers(chatId: chatId, filter: nil, limit: 200, query: query)
        return r?.members ?? []
    }

    static func isAdmin(_ s: ChatMemberStatus) -> Bool {
        switch s {
        case .chatMemberStatusCreator, .chatMemberStatusAdministrator: return true
        default: return false
        }
    }
}
