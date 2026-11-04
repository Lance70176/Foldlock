import SwiftUI

/// 偏好設定（⌘,）→ App 鎖
struct LockSettingsView: View {
    @EnvironmentObject private var lock: AppLockManager
    @State private var showSetup = false
    @State private var confirmRemove = false

    var body: some View {
        Form {
            Section {
                if lock.hasPasscode {
                    Toggle("啟用 App 鎖", isOn: $lock.isEnabled)
                    LabeledContent("密碼類型", value: lock.passcodeKind?.label ?? "-")
                    HStack {
                        Button("變更密碼…") { showSetup = true }
                        Button("移除密碼", role: .destructive) { confirmRemove = true }
                    }
                } else {
                    Text("尚未設定密碼。設定後即可啟用自動上鎖。")
                        .foregroundStyle(.secondary)
                    Button("設定密碼…") { showSetup = true }
                }
            } header: {
                Text("密碼")
            }

            Section {
                Picker("自動上鎖", selection: $lock.timeoutMinutes) {
                    ForEach(AppLockManager.timeoutChoices, id: \.self) {
                        Text("\($0) 分鐘未傳送訊息").tag($0)
                    }
                }
                Toggle("使用 Touch ID 解鎖", isOn: $lock.useBiometrics)
                    .disabled(!lock.biometricsAvailable)
                if !lock.biometricsAvailable {
                    Text("這台 Mac 沒有可用的 Touch ID，只能用密碼解鎖。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text("鎖定方式")
            }
            .disabled(!lock.hasPasscode)
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .sheet(isPresented: $showSetup) {
            PasscodeSetupView().environmentObject(lock)
        }
        .confirmationDialog("確定要移除密碼？", isPresented: $confirmRemove) {
            Button("移除並停用 App 鎖", role: .destructive) { lock.removePasscode() }
        }
    }
}
