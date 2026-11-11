import Foundation
import TDLibKit

/// 資料夾編輯用的可變草稿（TDLib 的 ChatFolder 是不可變 struct）
struct FolderDraft {
    var name = ""
    var icon = "Custom"
    var includeContacts = false
    var includeNonContacts = false
    var includeGroups = false
    var includeChannels = false
    var includeBots = false
    var excludeMuted = false
    var excludeRead = false
    var excludeArchived = false
    var includedChatIds: [Int64] = []
    // 下面這些編輯畫面不改，但要原樣保留寫回
    var excludedChatIds: [Int64] = []
    var pinnedChatIds: [Int64] = []
    var colorId = -1
    var isShareable = false

    init() {}

    init(_ f: ChatFolder) {
        name = f.name.text.text
        icon = f.icon?.name ?? "Custom"
        includeContacts = f.includeContacts
        includeNonContacts = f.includeNonContacts
        includeGroups = f.includeGroups
        includeChannels = f.includeChannels
        includeBots = f.includeBots
        excludeMuted = f.excludeMuted
        excludeRead = f.excludeRead
        excludeArchived = f.excludeArchived
        includedChatIds = f.includedChatIds
        excludedChatIds = f.excludedChatIds
        pinnedChatIds = f.pinnedChatIds
        colorId = f.colorId
        isShareable = f.isShareable
    }

    /// 至少要有一種「包含」條件，TDLib 才接受
    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && (includeContacts || includeNonContacts || includeGroups || includeChannels || includeBots
                || !includedChatIds.isEmpty || !pinnedChatIds.isEmpty)
    }

    var folder: ChatFolder {
        // 被手動加入的聊天不能同時在排除清單裡
        let included = Set(includedChatIds)
        return ChatFolder(
            colorId: colorId,
            excludeArchived: excludeArchived,
            excludeMuted: excludeMuted,
            excludeRead: excludeRead,
            excludedChatIds: excludedChatIds.filter { !included.contains($0) },
            icon: ChatFolderIcon(name: icon),
            includeBots: includeBots,
            includeChannels: includeChannels,
            includeContacts: includeContacts,
            includeGroups: includeGroups,
            includeNonContacts: includeNonContacts,
            includedChatIds: includedChatIds,
            isShareable: isShareable,
            name: ChatFolderName(animateCustomEmoji: false,
                                 text: FormattedText(entities: [], text: name.trimmingCharacters(in: .whitespaces))),
            pinnedChatIds: pinnedChatIds.filter { !included.contains($0) }
        )
    }
}

extension TelegramService {
    func loadFolder(_ id: Int) async -> FolderDraft? {
        guard let f = try? await client.getChatFolder(chatFolderId: id) else { return nil }
        return FolderDraft(f)
    }

    /// id 為 nil 時新增，否則編輯；成功回傳 true
    func saveFolder(id: Int?, _ draft: FolderDraft) async -> Bool {
        do {
            if let id {
                _ = try await client.editChatFolder(chatFolderId: id, folder: draft.folder)
            } else {
                _ = try await client.createChatFolder(folder: draft.folder)
            }
            return true
        } catch {
            report(error)
            return false
        }
    }

    func deleteFolder(_ id: Int) async {
        do {
            _ = try await client.deleteChatFolder(chatFolderId: id, leaveChatIds: [])
        } catch { report(error) }
    }

    /// 資料夾往前（-1）或往後（+1）移一格；「全部」的位置維持不變
    func moveFolder(_ id: Int, by delta: Int) async {
        var ids = folders.map(\.id)
        guard let i = ids.firstIndex(of: id), ids.indices.contains(i + delta) else { return }
        ids.swapAt(i, i + delta)
        do {
            _ = try await client.reorderChatFolders(chatFolderIds: ids, mainChatListPosition: mainListPosition)
        } catch { report(error) }
    }
}
