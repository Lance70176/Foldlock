import SwiftUI
import UserNotifications

@main
struct MyTelegramApp: App {
    /// D3：所有帳號；畫面綁定目前帳號（accounts.active）
    @StateObject private var accounts = AccountManager.shared
    @StateObject private var lock = AppLockManager()
    @StateObject private var language = LanguageManager.shared
    @AppStorage(ChatFontSize.key) private var fontSize = ChatFontSize.default
    /// L3／T2：主題色（換色時用 .id 讓畫面重建，各處的 AccentTheme.current 才會更新）
    @AppStorage(AccentTheme.key) private var accent = AccentTheme.green
    @AppStorage(TimeFormat.key) private var use24h = true
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("Foldlock") {
            ZStack {
                // 上鎖時內容完全隱藏（不只是蓋住），也不接受點擊與輔助功能讀取
                RootView()
                    .opacity(lock.isLocked ? 0 : 1)
                    .allowsHitTesting(!lock.isLocked)
                    .accessibilityHidden(lock.isLocked)
                if lock.isLocked {
                    LockScreen()
                }
            }
            .environmentObject(accounts.active)
            .environmentObject(accounts)
            .environmentObject(lock)
            .environmentObject(language)
            // 換語言或切換帳號 → 整個畫面重建（L() 文字、日期格式、聊天列表都換掉）
            .environment(\.locale, language.resolved.locale)
            .tint(accent.color)
            .id("\(language.resolved)|\(accounts.activeId)|\(accent.rawValue)|\(use24h)")
            .frame(minWidth: 820, minHeight: 520)
            // 上鎖時停止播放語音
            .onChange(of: lock.isLocked) { _, locked in if locked { VoicePlayer.shared.stop() } }
            .onAppear {
                // 輸入自動登出密碼 → 所有帳號一起登出（並刪除本機資料）
                lock.onDuress = { await accounts.logOutAll() }
                // App 鎖鎖定中，通知不顯示是誰、說了什麼
                accounts.hideNotificationContent = { lock.isLocked }
            }
        }
        .windowToolbarStyle(.unified)
        .commands {
            if AppLockManager.featureEnabled {
                CommandGroup(after: .appSettings) {
                    Button(L("立即鎖定")) { lock.lockNow() }
                        .keyboardShortcut("l", modifiers: .command)
                        .disabled(!lock.isEnabled || lock.isLocked)
                }
            }
            // D3：帳號選單（⌃1～⌃5 切換）
            CommandMenu(L("帳號")) {
                ForEach(Array(accounts.records.enumerated()), id: \.element.id) { i, r in
                    Button {
                        accounts.activate(r.id)
                    } label: {
                        if r.id == accounts.activeId {
                            Label(accounts.displayName(r.id), systemImage: "checkmark")
                        } else {
                            Text(accounts.displayName(r.id))
                        }
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .control)
                    .disabled(lock.isLocked || accounts.addingId != nil)
                }
                Divider()
                Button(L("新增帳號…")) { accounts.addAccount() }
                    .disabled(lock.isLocked || accounts.addingId != nil || accounts.records.count >= AccountManager.maxAccounts)
            }
            // 顯示選單：訊息文字大小
            CommandGroup(before: .toolbar) {
                Button(L("放大文字")) { fontSize = ChatFontSize.clamp(fontSize + 1) }
                    // 「+」跟「=」是同一顆鍵；綁 = 才不用多按 Shift（跟 Safari 一樣）
                    .keyboardShortcut("=", modifiers: .command)
                    .disabled(fontSize >= ChatFontSize.range.upperBound)
                Button(L("縮小文字")) { fontSize = ChatFontSize.clamp(fontSize - 1) }
                    .keyboardShortcut("-", modifiers: .command)
                    .disabled(fontSize <= ChatFontSize.range.lowerBound)
                Button(L("實際大小")) { fontSize = ChatFontSize.default }
                    .keyboardShortcut("0", modifiers: .command)
                Divider()
            }
        }

        // B1「在新視窗中開啟」：單一聊天的獨立視窗（同樣受 App 鎖保護）；記得是哪個帳號的聊天
        WindowGroup(L("聊天"), for: ChatWindowTarget.self) { $target in
            ZStack {
                if let target, let service = accounts.services[target.account] {
                    ChatWindow(chatId: target.chatId)
                        .environmentObject(service)
                        .opacity(lock.isLocked ? 0 : 1)
                        .allowsHitTesting(!lock.isLocked)
                        .accessibilityHidden(lock.isLocked)
                } else {
                    Text(L("這個帳號已經登出。")).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if lock.isLocked { LockScreen() }
            }
            .environmentObject(accounts)
            .environmentObject(lock)
            .environmentObject(language)
            .environment(\.locale, language.resolved.locale)
            .tint(accent.color)
            .id("\(language.resolved)|\(accent.rawValue)|\(use24h)")
            .frame(minWidth: 480, minHeight: 420)
        }
        .windowToolbarStyle(.unified)

        Settings {
            SettingsView()
                .environmentObject(lock)
                .environmentObject(language)
                .environment(\.locale, language.resolved.locale)
                .tint(accent.color)
                .id(language.resolved)
        }
    }
}

/// 獨立聊天視窗要開哪個帳號的哪個聊天
struct ChatWindowTarget: Codable, Hashable {
    let account: String
    let chatId: Int64
}

/// 獨立聊天視窗的內容
private struct ChatWindow: View {
    @EnvironmentObject private var telegram: TelegramService
    let chatId: Int64

    var body: some View {
        NavigationStack {
            if let chat = telegram.chats[chatId] {
                ChatView(chat: chat)
            } else {
                ProgressView()
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// 點系統通知要能回到 App 並打開該聊天
    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = NotificationManager.shared
        AppearanceMode.current.apply()
    }

    /// 結束前讓 TDLib 正常關閉資料庫，避免下次啟動資料庫損壞
    @MainActor
    func applicationWillTerminate(_ notification: Notification) {
        AccountManager.shared.shutdown()
    }
}
