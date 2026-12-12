import AppKit
import SwiftUI

/// 偏好設定（⌘,）→ App 鎖
struct LockSettingsView: View {
    @EnvironmentObject private var lock: AppLockManager
    @State private var showSetup = false
    @State private var showDuressSetup = false
    @State private var confirmRemove = false
    @State private var showFaceEnroll = false

    var body: some View {
        Form {
            Section {
                if lock.hasPasscode {
                    Toggle(L("啟用 App 鎖"), isOn: $lock.isEnabled)
                    LabeledContent(L("密碼類型"), value: lock.passcodeKind?.label ?? "-")
                    HStack {
                        Button(L("變更密碼…")) { showSetup = true }
                        Button(L("移除密碼"), role: .destructive) { confirmRemove = true }
                    }
                } else {
                    Text(L("尚未設定密碼。設定後即可啟用 App 鎖。"))
                        .foregroundStyle(.secondary)
                    Button(L("設定密碼…")) { showSetup = true }
                }
            } header: {
                Text(L("密碼"))
            }

            Section {
                if lock.hasDuressPasscode {
                    LabeledContent(L("自動登出密碼"), value: L("已設定"))
                    HStack {
                        Button(L("變更…")) { showDuressSetup = true }
                        Button(L("移除"), role: .destructive) { lock.removeDuressPasscode() }
                    }
                } else {
                    Button(L("設定自動登出密碼…")) { showDuressSetup = true }
                }
            } header: {
                Text(L("自動登出密碼"))
            } footer: {
                Text(L("在鎖定畫面輸入這組密碼，畫面會像正常解鎖，但同時登出 Foldlock 並刪除本機訊息資料，回到登入頁。只會登出這台 Mac 上的 Foldlock，不影響手機或其他裝置。位數與主密碼相同。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(!lock.isEnabled)

            Section {
                Toggle(L("閒置時自動鎖定"), isOn: $lock.autoLockEnabled)
                Picker(L("閒置多久後鎖定"), selection: $lock.timeout) {
                    ForEach(AutoLockTimeout.allCases) { Text($0.label).tag($0) }
                }
                .disabled(!lock.autoLockEnabled)
                Picker(L("怎樣算有在使用"), selection: $lock.activityMode) {
                    ForEach(IdleActivityMode.allCases) { Text($0.label).tag($0) }
                }
                .disabled(!lock.autoLockEnabled)
            } header: {
                Text(L("自動鎖定"))
            } footer: {
                Text(lock.autoLockEnabled
                     ? (lock.activityMode == .sendOnly
                        ? L("超過設定時間沒有傳出訊息就會上鎖。關閉自動鎖定後，開啟 App 與按 ⌘L 仍會上鎖。")
                        : L("超過設定時間沒有任何操作就會上鎖。關閉自動鎖定後，開啟 App 與按 ⌘L 仍會上鎖。"))
                     : L("已關閉閒置自動鎖定。開啟 App 與按 ⌘L 仍會上鎖。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(!lock.isEnabled)

            Section {
                Toggle(L("偵測到兩個人以上時鎖定"), isOn: Binding(
                    get: { lock.cameraGuardEnabled },
                    set: { on in Task { await lock.setCameraGuard(on) } }
                ))
                Toggle(L("加強偵測（人臉＋上半身，抓得到側臉）"), isOn: $lock.cameraEnhanced)
                    .disabled(!lock.cameraGuardEnabled)
                cameraStatus
            } header: {
                Text(L("攝影機偵測"))
            } footer: {
                Text(L("在本機用 Apple Vision 計算畫面中的人數，影像不存檔、不上傳。平常每 30 秒開攝影機拍 1 張就關（綠燈會閃一下），發現多人時保持開啟加速確認，連續 1.5 秒都是兩人以上才鎖定。只有 Foldlock 在最前面時才會拍，切到其他 App 或上鎖就停止。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(!lock.isEnabled)

            Section {
                Toggle(L("使用 Touch ID 解鎖"), isOn: $lock.useBiometrics)
                    .disabled(!lock.biometricsAvailable)
                if !lock.biometricsAvailable {
                    Text(L("這台 Mac 沒有可用的 Touch ID，只能用密碼解鎖。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text(L("解鎖"))
            }
            .disabled(!lock.hasPasscode)

            Section {
                Toggle(L("使用臉部解鎖"), isOn: $lock.faceUnlockEnabled)
                    .disabled(!lock.faceEnrolled)
                HStack {
                    Button(lock.faceEnrolled ? L("重新登錄／測試…") : L("登錄臉孔…")) { showFaceEnroll = true }
                    if lock.faceEnrolled {
                        Button(L("刪除臉孔資料"), role: .destructive) {
                            FaceTemplateStore.clear()
                            lock.refreshFaceEnrollment()
                        }
                    }
                }
                if lock.faceEnrolled {
                    HStack {
                        Text(L("嚴格")).font(.caption)
                        Slider(value: $lock.faceStrictness, in: 1.1...2.5)
                        Text(L("寬鬆")).font(.caption)
                    }
                }
            } header: {
                Text(L("臉部解鎖"))
            } footer: {
                Text(L("鎖定時看著鏡頭，認出是你就自動解鎖（只在 Foldlock 在前景時開鏡頭，最多 20 秒）。注意：Mac 鏡頭沒有深度感測，用你的照片可能也能解鎖；因「偵測到兩人以上」而上鎖、或輸錯過密碼時，一律要手動解鎖。只在本機比對，存的是特徵資料、不存照片。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(!lock.isEnabled)
        }
        .formStyle(.grouped)
        // 固定高度：內容較長時可以捲動（原本依內容撐高，超過螢幕的部分會被裁掉）
        .frame(width: 500, height: 600)
        .sheet(isPresented: $showSetup) {
            PasscodeSetupView().environmentObject(lock)
        }
        .sheet(isPresented: $showFaceEnroll) {
            FaceEnrollView().environmentObject(lock)
        }
        .sheet(isPresented: $showDuressSetup) {
            PasscodeSetupView(mode: .duress).environmentObject(lock)
        }
        .confirmationDialog(L("確定要移除密碼？"), isPresented: $confirmRemove) {
            Button(L("移除並停用 App 鎖"), role: .destructive) { lock.removePasscode() }
        }
    }

    @ViewBuilder
    private var cameraStatus: some View {
        switch lock.cameraPermission {
        case .denied:
            HStack {
                Text(L("攝影機權限已被拒絕")).foregroundStyle(.red)
                Spacer()
                Button(L("打開系統設定")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                }
            }
            .font(.callout)
        case .granted, .notDetermined:
            if let n = lock.detectedFaces {
                LabeledContent(L("目前偵測到"), value: L("%d 人", n))
                    .font(.callout)
            }
        }
    }
}
