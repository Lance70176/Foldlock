import AppKit
import Foundation
import TDLibKit

/// D3 多帳號：一個帳號 = 一個 TDLib client＋自己的資料夾。
/// 所有帳號同時連線（沒在看的帳號也能收通知、算未讀），畫面只綁定「目前帳號」。
/// TDLib 的接收迴圈是全程式共用的，所以所有 client 共用同一個 TDLibClientManager。
struct AccountRecord: Codable, Identifiable, Hashable {
    let id: String
    /// 相對於 Application Support/MyTelegram 的資料夾；"" = 舊版單帳號的位置（tdlib/、files/ 直接在根目錄）
    let folder: String
    var userId: Int64?
    var name: String
}

@MainActor
final class AccountManager: ObservableObject {
    static let shared = AccountManager()
    static let maxAccounts = 5

    @Published private(set) var records: [AccountRecord]
    @Published private(set) var activeId: String
    @Published private(set) var services: [String: TelegramService] = [:]
    /// 正在新增、還沒登入完成的帳號（取消時整個刪掉）
    @Published private(set) var addingId: String?
    private var beforeAdding: String?
    /// 已從清單拿掉、等 TDLib 關閉後才刪的資料夾（關閉前刪會跟 TDLib 寫檔衝突）
    private var closingFolders: [String: String] = [:]

    private let tdManager = TDLibClientManager()

    /// App 鎖鎖定中 → 通知不顯示內容（套用到每個帳號）
    var hideNotificationContent: () -> Bool = { false } {
        didSet { services.values.forEach { $0.shouldHideNotificationContent = hideNotificationContent } }
    }

    private static let listKey = "accounts.list"
    private static let activeKey = "accounts.active"

    static var baseFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MyTelegram", isDirectory: true)
    }

    var active: TelegramService { services[activeId] ?? services.values.first! }
    var activeRecord: AccountRecord? { records.first { $0.id == activeId } }
    var hasMultiple: Bool { records.count > 1 }

    private init() {
        var list: [AccountRecord] = []
        if let data = UserDefaults.standard.data(forKey: Self.listKey),
           let saved = try? JSONDecoder().decode([AccountRecord].self, from: data) {
            list = saved
        }
        // 第一次升級到多帳號：原本的單一帳號沿用舊資料夾，session 不會掉
        if list.isEmpty { list = [AccountRecord(id: "default", folder: "", userId: nil, name: "")] }
        records = list
        let saved = UserDefaults.standard.string(forKey: Self.activeKey) ?? ""
        activeId = list.contains { $0.id == saved } ? saved : list[0].id
        for r in list { services[r.id] = makeService(r) }
    }

    private func makeService(_ r: AccountRecord) -> TelegramService {
        let dir = r.folder.isEmpty ? Self.baseFolder : Self.baseFolder.appendingPathComponent(r.folder, isDirectory: true)
        let s = TelegramService(manager: tdManager, dataDir: dir, accountId: r.id)
        s.shouldHideNotificationContent = hideNotificationContent
        let id = r.id
        s.onReady = { [weak self] me in self?.accountReady(id, me: me) }
        s.onMeUpdated = { [weak self] me in self?.meUpdated(id, me: me) }
        // 只剩這個帳號時登出 → 重建 client 回登入頁；還有其他帳號 → 移除這個帳號
        s.shouldRecreateAfterLogout = { [weak self] in (self?.records.count ?? 1) <= 1 }
        s.onClosed = { [weak self] in self?.clientClosed(id) }
        return s
    }

    private func save() {
        if let data = try? JSONEncoder().encode(records) { UserDefaults.standard.set(data, forKey: Self.listKey) }
        UserDefaults.standard.set(activeId, forKey: Self.activeKey)
    }

    // MARK: - 切換、新增、移除

    func activate(_ id: String) {
        guard services[id] != nil, id != activeId else { return }
        VoicePlayer.shared.stop()
        activeId = id
        save()
    }

    func addAccount() {
        guard records.count < Self.maxAccounts, addingId == nil else { return }
        let id = UUID().uuidString
        let r = AccountRecord(id: id, folder: "accounts/\(id)", userId: nil, name: "")
        records.append(r)
        services[id] = makeService(r)
        beforeAdding = activeId
        addingId = id
        VoicePlayer.shared.stop()
        activeId = id
        save()
    }

    /// 取消新增（或移除一個還沒登入的帳號）：切回原本的帳號、關掉 client；資料夾等關閉完成再刪
    func discardActive() {
        let id = activeId
        guard records.count > 1, let r = records.first(where: { $0.id == id }) else { return }
        let back = (addingId == id ? beforeAdding : nil) ?? records.first { $0.id != id }?.id
        closingFolders[id] = r.folder
        detach(id)
        if let back { activeId = back }
        save()
        services[id]?.closeClient()
    }

    /// 從清單拿掉（畫面立即切走），service 保留到 TDLib 關閉
    private func detach(_ id: String) {
        guard let r = records.first(where: { $0.id == id }) else { return }
        closingFolders[id] = closingFolders[id] ?? r.folder
        records.removeAll { $0.id == id }
        if addingId == id { addingId = nil; beforeAdding = nil }
        if activeId == id, let first = records.first { activeId = first.id }
        save()
        refreshBadge()
    }

    /// TDLib 回報 client 已關閉（登出完成或取消）：釋放 service、刪資料夾
    private func clientClosed(_ id: String) {
        detach(id)
        services[id] = nil
        if let folder = closingFolders.removeValue(forKey: id), !folder.isEmpty {
            try? FileManager.default.removeItem(at: Self.baseFolder.appendingPathComponent(folder, isDirectory: true))
        }
        refreshBadge()
    }

    private func accountReady(_ id: String, me: User?) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        if let me {
            // 同一個 Telegram 帳號登入兩次沒有意義 → 登出剛加的這個（只結束這個新 session）
            if addingId == id, records.contains(where: { $0.id != id && $0.userId == me.id }) {
                // 先切回原本的帳號並在那裡顯示提示（新帳號登出後就會被移除，提示放它身上看不到）
                let back = beforeAdding ?? records.first { $0.id != id }?.id
                if let back { activeId = back; save() }
                services[back ?? ""]?.lastError = L("這個帳號已經登入了。")
                Task { await services[id]?.logOut() }
                return
            }
            records[i].userId = me.id
            records[i].name = [me.firstName, me.lastName].filter { !$0.isEmpty }.joined(separator: " ")
        }
        if addingId == id { addingId = nil; beforeAdding = nil }
        save()
    }

    /// 改名後同步帳號清單上的名稱
    private func meUpdated(_ id: String, me: User) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        let name = [me.firstName, me.lastName].filter { !$0.isEmpty }.joined(separator: " ")
        guard records[i].name != name else { return }
        records[i].name = name
        save()
    }

    /// 自動登出密碼：所有帳號一起登出
    func logOutAll() async {
        ChatBackgroundStyle.removeCustomImage()
        for s in Array(services.values) { await s.logOut() }
    }

    func shutdown() {
        tdManager.closeClients()
    }

    // MARK: - 未讀與通知

    func unread(_ id: String) -> Int { services[id]?.dockUnread ?? 0 }

    /// Dock 數字 = 所有帳號未讀加總
    func refreshBadge() {
        let total = services.values.reduce(0) { $0 + $1.dockUnread }
        NotificationManager.shared.updateDockBadge(total)
    }

    func displayName(_ id: String) -> String {
        let n = records.first { $0.id == id }?.name ?? ""
        return n.isEmpty ? L("新帳號") : n
    }

    /// 點通知：切到該帳號並打開聊天
    func openFromNotification(account: String?, chatId: Int64) {
        if let account, services[account] != nil { activate(account) }
        active.pendingOpenChat = chatId
    }
}
