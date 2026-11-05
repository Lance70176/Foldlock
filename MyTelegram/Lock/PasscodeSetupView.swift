import SwiftUI

/// 設定／變更密碼：（變更時先驗證舊密碼）→ 選類型 → 輸入 → 再輸入一次確認
/// duress 模式：設定「自動登出密碼」，先驗證主密碼，類型固定和主密碼相同
struct PasscodeSetupView: View {
    enum Mode { case main, duress }

    var mode: Mode = .main

    @EnvironmentObject private var lock: AppLockManager
    @Environment(\.dismiss) private var dismiss

    private enum Step { case verifyOld, enter, confirm }

    @State private var step: Step = .enter
    @State private var kind: PasscodeKind = .six
    @State private var code = ""
    @State private var first = ""
    @State private var error: String?

    var body: some View {
        VStack(spacing: 18) {
            Text(title).font(.title3.bold())

            if step == .enter, mode == .main {
                Picker(L("密碼類型"), selection: $kind) {
                    ForEach(PasscodeKind.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 360)
                .onChange(of: kind) { _, _ in code = "" }
            }

            Text(subtitle).foregroundStyle(.secondary)

            PasscodeField(kind: step == .verifyOld ? (lock.passcodeKind ?? kind) : kind,
                          code: $code, onSubmit: submit)
                .id("\(step)-\(kind)")

            if kind == .custom || (step == .verifyOld && lock.passcodeKind == .custom) {
                Button(L("下一步")) { submit(code) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(code.isEmpty)
            }

            Text(error ?? " ").font(.callout).foregroundStyle(.red)

            Button(L("取消"), role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(30)
        .frame(width: 440)
        .onAppear {
            if let k = lock.passcodeKind {
                kind = k
                step = .verifyOld
            }
        }
    }

    private var title: String {
        switch mode {
        case .main: return lock.hasPasscode ? L("變更密碼") : L("設定密碼")
        case .duress: return lock.hasDuressPasscode ? L("變更自動登出密碼") : L("設定自動登出密碼")
        }
    }

    private var subtitle: String {
        switch step {
        case .verifyOld: return mode == .duress ? L("請先輸入主密碼") : L("請先輸入目前的密碼")
        case .enter:
            let what = mode == .duress ? L("自動登出密碼（需與主密碼不同）") : L("新密碼")
            return kind == .custom ? L("輸入%@，任意長度，按 Enter 繼續", what) : L("輸入 %d 位數字%@", kind.digitCount!, what)
        case .confirm: return L("再輸入一次確認")
        }
    }

    private func submit(_ input: String) {
        switch step {
        case .verifyOld:
            if lock.verifyCurrent(input) {
                error = nil
                step = .enter
            } else {
                error = L("密碼錯誤")
            }
        case .enter:
            guard kind.isValid(input) else { error = L("密碼格式不符"); return }
            first = input
            error = nil
            step = .confirm
        case .confirm:
            guard input == first else {
                error = L("兩次輸入不一致，請重新設定")
                first = ""
                step = .enter
                code = ""
                return
            }
            do {
                switch mode {
                case .main: try lock.setPasscode(input, kind: kind)
                case .duress: try lock.setDuressPasscode(input)
                }
                dismiss()
            } catch let e {
                error = e.localizedDescription
                first = ""
                step = .enter
            }
        }
        code = ""
    }
}
