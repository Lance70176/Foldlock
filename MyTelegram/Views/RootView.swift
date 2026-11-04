import SwiftUI

struct RootView: View {
    @EnvironmentObject private var telegram: TelegramService

    var body: some View {
        Group {
            switch telegram.authStep {
            case .ready:
                MainView()
            case .starting, .loggingOut, .closed:
                ProgressView("連線中…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .missingApiKeys:
                MessageScreen(
                    icon: "key.fill",
                    title: "缺少 API 金鑰",
                    detail: "請到 https://my.telegram.org 申請 api_id / api_hash，\n填入 Config/Secrets.xcconfig 後重新編譯。"
                )
            case .unsupported(let reason):
                MessageScreen(icon: "exclamationmark.triangle", title: "無法登入", detail: reason)
            default:
                LoginView()
            }
        }
        .alert(
            "發生錯誤",
            isPresented: Binding(
                get: { telegram.lastError != nil },
                set: { if !$0 { telegram.lastError = nil } }
            ),
            actions: { Button("好") {} },
            message: { Text(telegram.lastError ?? "") }
        )
    }
}

private struct MessageScreen: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 40)).foregroundStyle(.secondary)
            Text(title).font(.title2.bold())
            Text(detail).multilineTextAlignment(.center).foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
