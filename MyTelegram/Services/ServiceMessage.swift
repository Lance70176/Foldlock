import Foundation
import TDLibKit

/// 系統訊息（建立群組、加人、改名、置頂…）：聊天室裡置中灰字顯示，不畫成某人發的泡泡
extension MessageContent {
    var isService: Bool {
        switch self {
        case .messageBasicGroupChatCreate, .messageSupergroupChatCreate,
             .messageChatChangeTitle, .messageChatChangePhoto, .messageChatDeletePhoto,
             .messageChatAddMembers, .messageChatJoinByLink, .messageChatJoinByRequest,
             .messageChatDeleteMember, .messageChatUpgradeTo, .messageChatUpgradeFrom,
             .messagePinMessage, .messageScreenshotTaken, .messageChatSetMessageAutoDeleteTime,
             .messageChatSetTheme, .messageChatSetBackground, .messageCustomServiceAction,
             .messageVideoChatScheduled, .messageVideoChatStarted, .messageVideoChatEnded,
             .messageInviteVideoChatParticipants, .messageForumTopicCreated, .messageForumTopicEdited,
             .messageContactRegistered, .messageBotWriteAccessAllowed,
             .messageChatOwnerChanged, .messageChatOwnerLeft, .messageChatHasProtectedContentToggled:
            return true
        default:
            return false
        }
    }
}

extension TelegramService {
    /// 系統訊息的完整句子（含是誰做的）；不是系統訊息就回 previewText
    func serviceText(_ m: Message) -> String {
        let actor = senderAvatar(of: m).title
        let actorId: Int64? = {
            if case .messageSenderUser(let s) = m.senderId { return s.userId }
            return nil
        }()
        func names(_ ids: [Int64]) -> String {
            ids.map(userDisplayName).joined(separator: L("、"))
        }

        switch m.content {
        case .messageBasicGroupChatCreate(let c):
            return L("%@ 建立了群組「%@」", actor, c.title)
        case .messageSupergroupChatCreate(let c):
            return m.isChannelPost ? L("頻道「%@」已建立", c.title) : L("%@ 建立了群組「%@」", actor, c.title)
        case .messageChatChangeTitle(let c):
            return L("%@ 把群組名稱改成「%@」", actor, c.title)
        case .messageChatChangePhoto:
            return L("%@ 更新了群組頭像", actor)
        case .messageChatDeletePhoto:
            return L("%@ 移除了群組頭像", actor)
        case .messageChatAddMembers(let c):
            if let actorId, c.memberUserIds == [actorId] { return L("%@ 加入了群組", actor) }
            return L("%@ 邀請了 %@", actor, names(c.memberUserIds))
        case .messageChatJoinByLink:
            return L("%@ 透過邀請連結加入群組", actor)
        case .messageChatJoinByRequest:
            return L("%@ 的加入申請已通過", actor)
        case .messageChatDeleteMember(let c):
            if c.userId == actorId { return L("%@ 離開了群組", actor) }
            return L("%@ 將 %@ 移出群組", actor, userDisplayName(c.userId))
        case .messageChatOwnerChanged(let c):
            if c.newOwnerUserId == actorId { return L("%@ 成為群組擁有者", actor) }
            return L("%@ 把群組擁有者轉移給 %@", actor, userDisplayName(c.newOwnerUserId))
        case .messageChatOwnerLeft(let c):
            if c.newOwnerUserId == 0 { return L("群組擁有者離開了群組") }
            return L("群組擁有者離開了群組，%@ 將成為新的擁有者", userDisplayName(c.newOwnerUserId))
        case .messageChatHasProtectedContentToggled(let c):
            return c.newHasProtectedContent ? L("%@ 禁止了轉傳與儲存內容", actor) : L("%@ 允許轉傳與儲存內容", actor)
        case .messageChatUpgradeTo, .messageChatUpgradeFrom:
            return L("群組已升級為超級群組")
        case .messagePinMessage:
            return L("%@ 置頂了一則訊息", actor)
        case .messageScreenshotTaken:
            return L("%@ 截取了螢幕畫面", actor)
        case .messageChatSetMessageAutoDeleteTime(let c):
            if c.messageAutoDeleteTime == 0 { return L("%@ 關閉了訊息自動刪除", actor) }
            return L("%@ 將訊息設為 %@ 後自動刪除", actor, Self.durationText(c.messageAutoDeleteTime))
        case .messageChatSetTheme:
            return L("%@ 更換了聊天主題", actor)
        case .messageChatSetBackground:
            return L("%@ 更換了聊天背景", actor)
        case .messageCustomServiceAction(let c):
            return c.text
        case .messageVideoChatScheduled:
            return L("%@ 排定了語音聊天", actor)
        case .messageVideoChatStarted:
            return L("%@ 開始了語音聊天", actor)
        case .messageVideoChatEnded(let c):
            return L("語音聊天已結束（%@）", Self.durationText(c.duration))
        case .messageInviteVideoChatParticipants(let c):
            return L("%@ 邀請 %@ 加入語音聊天", actor, names(c.userIds))
        case .messageForumTopicCreated(let c):
            return L("%@ 建立了話題「%@」", actor, c.name)
        case .messageForumTopicEdited:
            return L("%@ 修改了話題", actor)
        case .messageContactRegistered:
            return L("%@ 加入了 Telegram", actor)
        case .messageBotWriteAccessAllowed:
            return L("你允許了這個 bot 傳訊息給你")
        default:
            return m.content.previewText
        }
    }

    static func durationText(_ seconds: Int) -> String {
        let f = DateComponentsFormatter()
        var cal = Calendar.current
        cal.locale = LanguageManager.current.locale
        f.calendar = cal
        f.unitsStyle = .full
        f.maximumUnitCount = 1
        f.allowedUnits = [.year, .month, .weekOfMonth, .day, .hour, .minute, .second]
        return f.string(from: TimeInterval(seconds)) ?? "\(seconds)s"
    }
}
