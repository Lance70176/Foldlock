import Foundation
import TDLibKit

/// 建立群組／頻道（秘密聊天沿用 TelegramService+Secret 的 startSecretChat）
extension TelegramService {
    /// 聯絡人（依名字排序）；getContacts 回來前 TDLib 通常已送 updateUser，缺的再補抓
    func loadContacts() async -> [Int64] {
        guard let r = try? await client.getContacts() else { return [] }
        for id in r.userIds where users[id] == nil { await loadUser(id) }
        return r.userIds.sorted {
            userDisplayName($0).localizedCaseInsensitiveCompare(userDisplayName($1)) == .orderedAscending
        }
    }

    func userDisplayName(_ id: Int64) -> String {
        guard let u = users[id] else { return "…" }
        let n = [u.firstName, u.lastName].filter { !$0.isEmpty }.joined(separator: " ")
        return n.isEmpty ? L("已刪除的帳號") : n
    }

    /// 一般群組：成員可以是空的（之後再邀請）。成功回傳 chatId 並打開
    func createGroup(title: String, userIds: [Int64], photo: URL?) async -> Bool {
        do {
            let r = try await client.createNewBasicGroupChat(messageAutoDeleteTime: 0, title: title, userIds: userIds)
            reportFailedMembers(r.failedToAddMembers)
            await finishCreate(chatId: r.chatId, photo: photo)
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// 頻道：建立後再把選的聯絡人加為訂閱者
    func createChannel(title: String, description: String, userIds: [Int64], photo: URL?) async -> Bool {
        do {
            let chat = try await client.createNewSupergroupChat(
                description: description, forImport: false, isChannel: true, isForum: false,
                location: nil, messageAutoDeleteTime: 0, title: title)
            if !userIds.isEmpty {
                do {
                    reportFailedMembers(try await client.addChatMembers(chatId: chat.id, userIds: userIds))
                } catch { report(error) }
            }
            await finishCreate(chatId: chat.id, photo: photo)
            return true
        } catch {
            report(error)
            return false
        }
    }

    private func finishCreate(chatId: Int64, photo: URL?) async {
        if let photo {
            do {
                _ = try await client.setChatPhoto(
                    chatId: chatId,
                    photo: .inputChatPhotoStatic(InputChatPhotoStatic(photo: .inputFileLocal(InputFileLocal(path: photo.path)))))
            } catch { report(error) }
        }
        NotificationCenter.default.post(name: .openChat, object: nil, userInfo: ["chatId": chatId])
    }

    private func reportFailedMembers(_ f: FailedToAddMembers) {
        let n = f.failedToAddMembers.count
        if n > 0 { lastError = L("有 %d 位成員因隱私設定無法直接加入，可改傳邀請連結給他們。", n) }
    }
}
