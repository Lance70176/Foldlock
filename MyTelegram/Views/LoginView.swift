import SwiftUI

struct LoginView: View {
    @EnvironmentObject private var telegram: TelegramService
    @State private var phone = ""
    @State private var code = ""
    @State private var password = ""
    @State private var busy = false

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "paperplane.circle.fill")
                .font(.system(size: 72))
                .foregroundStyle(.tint)
            Text("MyTelegram").font(.largeTitle.bold())

            Group {
                switch telegram.authStep {
                case .waitPhone:
                    step(
                        title: "輸入手機號碼",
                        hint: "含國碼，例如 +886912345678。登入後會建立一個獨立的新授權，不影響其他裝置。",
                        field: TextField("+886…", text: $phone),
                        button: "下一步"
                    ) { await telegram.submitPhone(phone) }

                case .waitCode(let p):
                    step(
                        title: "輸入驗證碼",
                        hint: "驗證碼已傳送到 \(p) 的 Telegram（其他已登入的裝置）。",
                        field: TextField("12345", text: $code),
                        button: "登入"
                    ) { await telegram.submitCode(code) }

                case .waitPassword(let hint):
                    step(
                        title: "輸入兩步驟驗證密碼",
                        hint: hint.isEmpty ? "此帳號有設定雲端密碼。" : "提示：\(hint)",
                        field: SecureField("密碼", text: $password),
                        button: "登入"
                    ) { await telegram.submitPassword(password) }

                default:
                    EmptyView()
                }
            }
            .frame(width: 320)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func step<F: View>(
        title: String, hint: String, field: F, button: String,
        action: @escaping () async -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            Text(hint).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            field
                .textFieldStyle(.roundedBorder)
                .onSubmit { run(action) }
            Button {
                run(action)
            } label: {
                HStack {
                    if busy { ProgressView().controlSize(.small) }
                    Text(button).frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(busy)
        }
    }

    private func run(_ action: @escaping () async -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            await action()
            busy = false
        }
    }
}
