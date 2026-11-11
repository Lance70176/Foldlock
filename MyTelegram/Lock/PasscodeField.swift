import SwiftUI

/// 密碼輸入：固定位數時顯示圓點並在輸滿時自動送出；不限長度時按 Enter 送出
struct PasscodeField: View {
    let kind: PasscodeKind
    @Binding var code: String
    var disabled = false
    let onSubmit: (String) -> Void

    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 14) {
            if let n = kind.digitCount {
                HStack(spacing: 12) {
                    ForEach(0..<n, id: \.self) { i in
                        Circle()
                            .strokeBorder(.secondary, lineWidth: 1.5)
                            .background(Circle().fill(i < code.count ? Color.primary : .clear))
                            .frame(width: 14, height: 14)
                    }
                }
                // 隱藏的輸入框負責接收鍵盤。
                // 去掉外框與焦點效果，否則 App 在前景時 macOS 會在圓點下畫一個藍色焦點框
                SecureField("", text: $code)
                    .textFieldStyle(.plain)
                    .focusEffectDisabled()
                    .focused($focused)
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    .allowsHitTesting(false)
                    .onChange(of: code) { _, new in
                        let digits = String(new.filter(\.isASCIIDigit).prefix(n))
                        if digits != new { code = digits; return }
                        if digits.count == n { onSubmit(digits) }
                    }
            } else {
                SecureField(L("密碼"), text: $code)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 240)
                    .focused($focused)
                    .onSubmit { if !code.isEmpty { onSubmit(code) } }
            }
        }
        .disabled(disabled)
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .onAppear { focused = true }
        .onChange(of: disabled) { _, d in if !d { focused = true } }
    }
}
