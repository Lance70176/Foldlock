import SwiftUI

@main
struct MyTelegramApp: App {
    @StateObject private var telegram = TelegramService()
    @StateObject private var lock = AppLockManager()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("MyTelegram") {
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
            .frame(minWidth: 820, minHeight: 520)
            .onAppear {
                appDelegate.telegram = telegram
                // 輸入自動登出密碼 → 登出 Telegram（並刪除本機資料）
                lock.onDuress = { await telegram.logOut() }
            }
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(after: .appSettings) {
                Button("立即鎖定") { lock.lockNow() }
                    .keyboardShortcut("l", modifiers: .command)
                    .disabled(!lock.isEnabled || lock.isLocked)
            }
        }

        Settings {
            LockSettingsView()
                .environmentObject(lock)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var telegram: TelegramService?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// 結束前讓 TDLib 正常關閉資料庫，避免下次啟動資料庫損壞
    @MainActor
    func applicationWillTerminate(_ notification: Notification) {
        telegram?.shutdown()
    }
}
