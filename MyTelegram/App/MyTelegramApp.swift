import SwiftUI
import UserNotifications

@main
struct MyTelegramApp: App {
    @StateObject private var telegram = TelegramService()
    @StateObject private var lock = AppLockManager()
    @StateObject private var language = LanguageManager.shared
    @AppStorage(ChatFontSize.key) private var fontSize = ChatFontSize.default
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("MyTG") {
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
            .environmentObject(telegram)
            .environmentObject(lock)
            .environmentObject(language)
            // 換語言 → 整個畫面重建，所有 L() 文字與日期格式立即換掉
            .environment(\.locale, language.resolved.locale)
            .id(language.resolved)
            .frame(minWidth: 820, minHeight: 520)
            // 上鎖時停止播放語音
            .onChange(of: lock.isLocked) { _, locked in if locked { VoicePlayer.shared.stop() } }
            .onAppear {
                appDelegate.telegram = telegram
                // 輸入自動登出密碼 → 登出 Telegram（並刪除本機資料）
                lock.onDuress = { await telegram.logOut() }
                // App 鎖鎖定中，通知不顯示是誰、說了什麼
                telegram.shouldHideNotificationContent = { lock.isLocked }
            }
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(after: .appSettings) {
                Button(L("立即鎖定")) { lock.lockNow() }
                    .keyboardShortcut("l", modifiers: .command)
                    .disabled(!lock.isEnabled || lock.isLocked)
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

        // B1「在新視窗中開啟」：單一聊天的獨立視窗（同樣受 App 鎖保護）
        WindowGroup(L("聊天"), for: Int64.self) { $chatId in
            ZStack {
                if let id = chatId {
                    ChatWindow(chatId: id)
                        .opacity(lock.isLocked ? 0 : 1)
                        .allowsHitTesting(!lock.isLocked)
                        .accessibilityHidden(lock.isLocked)
                }
                if lock.isLocked { LockScreen() }
            }
            .environmentObject(telegram)
            .environmentObject(lock)
            .environmentObject(language)
            .environment(\.locale, language.resolved.locale)
            .id(language.resolved)
            .frame(minWidth: 480, minHeight: 420)
        }
        .windowToolbarStyle(.unified)

        Settings {
            SettingsView()
                .environmentObject(lock)
                .environmentObject(language)
                .environment(\.locale, language.resolved.locale)
                .id(language.resolved)
        }
    }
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
    weak var telegram: TelegramService?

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
        telegram?.shutdown()
    }
}
