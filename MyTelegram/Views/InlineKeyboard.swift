import SwiftUI
import TDLibKit

/// Bot 訊息泡泡正下方的按鈕（inline keyboard）：每個 row 一列，一列可能有 1～2 個按鈕
struct InlineKeyboard: View {
    @EnvironmentObject private var telegram: TelegramService
    @Environment(\.openURL) private var openURL
    @AppStorage(UIScale.key) private var ui = UIScale.default
    let message: Message
    let maxWidth: CGFloat

    var body: some View {
        let rows = TelegramService.inlineRows(of: message)
        if !rows.isEmpty {
            VStack(spacing: 4) {
                ForEach(rows.indices, id: \.self) { r in
                    HStack(spacing: 4) {
                        ForEach(rows[r].indices, id: \.self) { c in
                            button(rows[r][c], row: r, col: c)
                        }
                    }
                }
            }
            .frame(maxWidth: maxWidth)
        }
    }

    private func button(_ b: InlineKeyboardButton, row: Int, col: Int) -> some View {
        let busy = telegram.pressingButtons.contains(TelegramService.buttonKey(message, row: row, col: col))
        let accent = AccentTheme.current.color
        return Button {
            telegram.press(b, in: message, row: row, col: col, openURL: { openURL($0) })
        } label: {
            HStack(spacing: 4) {
                if busy { ProgressView().controlSize(.mini) }
                // 按鈕文字可能將近 60 字：允許換行，不讓按鈕被擠掉
                Text(b.text)
                    .font(.system(size: 13 * ui, weight: .medium))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let icon = Self.icon(b.type) {
                    Image(systemName: icon).font(.system(size: 10 * ui))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 30 * ui)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 8).fill(accent.opacity(0.14)))
            .foregroundStyle(accent)
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .help(b.text)
    }

    private static func icon(_ t: InlineKeyboardButtonType) -> String? {
        switch t {
        case .inlineKeyboardButtonTypeUrl, .inlineKeyboardButtonTypeLoginUrl: return "arrow.up.right"
        case .inlineKeyboardButtonTypeCopyText: return "doc.on.doc"
        default: return nil
        }
    }
}

/// 按鈕回覆的短提示，浮在聊天畫面下方
struct CallbackToast: View {
    @EnvironmentObject private var telegram: TelegramService

    var body: some View {
        if let text = telegram.callbackToast {
            Text(text)
                .font(.system(size: 13))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Capsule().fill(.black.opacity(0.78)))
                .foregroundStyle(.white)
                .frame(maxWidth: 460)
                .padding(.bottom, 80)
                .transition(.opacity)
                .allowsHitTesting(false)
        }
    }
}
