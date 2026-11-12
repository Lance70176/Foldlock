import SwiftUI

struct RootView: View {
    @EnvironmentObject private var telegram: TelegramService
    @EnvironmentObject private var accounts: AccountManager

    var body: some View {
        content
            // D3：新增帳號（或某個帳號需要重新登入）時，可以取消並回到其他帳號
            .overlay(alignment: .topLeading) {
                if telegram.authStep != .ready, accounts.hasMultiple {
                    Button {
                        accounts.discardActive()
                    } label: {
                        Label(accounts.addingId == accounts.activeId ? L("取消新增帳號") : L("移除此帳號"),
                              systemImage: "chevron.left")
                    }
                    .buttonStyle(.bordered)
                    .padding(16)
                }
            }
    }

    private var content: some View {
        Group {
            switch telegram.authStep {
            case .ready:
                MainView()
            case .starting, .loggingOut, .closed:
                ProgressView(L("連線中…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .missingApiKeys:
                ApiKeyForm()
            case .unsupported(let reason):
                MessageScreen(icon: "exclamationmark.triangle", title: L("無法登入"), detail: reason)
            default:
                LoginView()
            }
        }
        .alert(
            L("發生錯誤"),
            isPresented: Binding(
                get: { telegram.lastError != nil },
                set: { if !$0 { telegram.lastError = nil } }
            ),
            actions: { Button(L("好")) {} },
            message: { Text(telegram.lastError ?? "") }
        )
    }
}

/// 第一次開啟：輸入 Telegram API 金鑰（存到這台 Mac 的 Keychain，不用重新編譯）
private struct ApiKeyForm: View {
    @EnvironmentObject private var telegram: TelegramService
    @State private var apiId = ""
    @State private var apiHash = ""
    @State private var invalid = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "key.fill").font(.system(size: 40)).foregroundStyle(.secondary)
            Text(L("設定 Telegram API 金鑰")).font(.title2.bold())
            Text(L("到 my.telegram.org → API development tools 建立 App 後，\n把 api_id 與 api_hash 填在下面。只會存在這台 Mac 的 Keychain。"))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Link(L("開啟 my.telegram.org"), destination: URL(string: "https://my.telegram.org/apps")!)

            VStack(alignment: .leading, spacing: 8) {
                TextField(L("api_id（數字）"), text: $apiId)
                SecureField(L("api_hash（32 位英數字）"), text: $apiHash)
                    .onSubmit(save)
            }
            .textFieldStyle(.roundedBorder)
            .frame(width: 320)

            if invalid {
                Text(L("格式不正確：api_id 應為數字，api_hash 應為 32 位英數字")).font(.callout).foregroundStyle(.red)
            }

            Button(L("儲存並繼續"), action: save)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(apiId.isEmpty || apiHash.isEmpty)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func save() {
        guard let keys = ApiKeyStore.validate(apiId: apiId, apiHash: apiHash) else {
            invalid = true
            return
        }
        invalid = false
        telegram.saveApiKeys(keys)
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
