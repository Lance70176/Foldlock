import AppKit
import Foundation
import TDLibKit

/// Bot 訊息下方的 inline keyboard（決策卡、權限卡的選項按鈕）
extension TelegramService {
    /// 訊息掛的 inline keyboard；沒有、或已被 bot 清空（結案後 inline_keyboard: []）就回空陣列
    static func inlineRows(of m: Message) -> [[InlineKeyboardButton]] {
        guard case .replyMarkupInlineKeyboard(let k)? = m.replyMarkup else { return [] }
        return k.rows.filter { !$0.isEmpty }
    }

    static func buttonKey(_ m: Message, row: Int, col: Int) -> String {
        "\(m.chatId):\(m.id):\(row):\(col)"
    }

    /// 按下 inline 按鈕。callback 的 data 是原始 bytes，原封不動送回去
    func press(_ button: InlineKeyboardButton, in m: Message, row: Int, col: Int,
               openURL: @escaping (URL) -> Void) {
        switch button.type {
        case .inlineKeyboardButtonTypeCallback(let c):
            let key = Self.buttonKey(m, row: row, col: col)
            guard !pressingButtons.contains(key) else { return }
            pressingButtons.insert(key)
            Task {
                defer { pressingButtons.remove(key) }
                do {
                    let answer = try await client.getCallbackQueryAnswer(
                        chatId: m.chatId, messageId: m.id,
                        payload: .callbackQueryPayloadData(CallbackQueryPayloadData(data: c.data))
                    )
                    if answer.showAlert, !answer.text.isEmpty {
                        lastError = answer.text
                    } else if !answer.text.isEmpty {
                        showToast(answer.text)
                    }
                    if !answer.url.isEmpty, let u = URL(string: answer.url) { openURL(u) }
                } catch {
                    // bot 沒在時限內回覆 → TDLib 回錯誤；卡片若被編輯仍會照常更新
                    showToast(L("按鈕沒有回應：%@", Self.describe(error)))
                }
                // 保險：bot 編輯了卡片但 update 還沒到時，主動抓一次最新內容（按鈕消失）
                refreshMessage(chatId: m.chatId, messageId: m.id)
            }
        case .inlineKeyboardButtonTypeUrl(let u):
            if let url = URL(string: u.url) { openURL(url) }
        case .inlineKeyboardButtonTypeLoginUrl(let u):
            if let url = URL(string: u.url) { openURL(url) }
        case .inlineKeyboardButtonTypeCopyText(let t):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(t.text, forType: .string)
            showToast(L("已複製"))
        default:
            showToast(L("這種按鈕請在手機上操作"))
        }
    }

    func showToast(_ text: String) {
        callbackToast = text
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if callbackToast == text { callbackToast = nil }
        }
    }

    private static func describe(_ error: Swift.Error) -> String {
        if let e = error as? TDLibKit.Error { return e.message }
        return error.localizedDescription
    }
}
