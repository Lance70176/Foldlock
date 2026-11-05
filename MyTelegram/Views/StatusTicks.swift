import SwiftUI

/// 自己發出訊息的狀態圖示：🕒 傳送中、✓ 已送出、✓✓ 已讀、❗ 失敗
struct StatusTicks: View {
    let status: OutgoingStatus
    var color: Color = .accentColor

    var body: some View {
        Group {
            switch status {
            case .pending:
                Image(systemName: "clock")
            case .failed:
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
            case .sent:
                Image(systemName: "checkmark")
            case .read:
                // 兩個勾疊在一起 = 已讀
                HStack(spacing: -6) {
                    Image(systemName: "checkmark")
                    Image(systemName: "checkmark")
                }
            }
        }
        .font(.system(size: 10, weight: .bold))
        .foregroundStyle(color)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        switch status {
        case .pending: return L("傳送中")
        case .failed: return L("傳送失敗")
        case .sent: return L("已送出")
        case .read: return L("已讀")
        }
    }
}
