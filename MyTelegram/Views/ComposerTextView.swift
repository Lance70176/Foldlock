import AppKit
import SwiftUI

/// 聊天輸入框：隨內容長高到 maxLines 行，超過就在框內捲動（有捲軸、滑鼠／觸控板可捲）。
/// SwiftUI 的 TextField(axis: .vertical) 在 macOS 超過行數後不能用滾輪捲，所以改用 NSTextView。
struct ComposerTextView: NSViewRepresentable {
    enum Key { case up, down, tab, escape }

    @Binding var text: String
    /// 設成 true → 讓輸入框取得焦點，完成後自動改回 false
    @Binding var focusRequest: Bool
    /// 輸入框目前是不是焦點（游標在裡面）：提示文字靠這個隱藏，免得跟輸入法還沒選字的注音重疊
    @Binding var isFocused: Bool
    /// 游標位置（UTF-16 位移），跟著輸入框即時更新（@提及用）
    @Binding var caret: Int
    /// 程式改內容時要把游標放哪（UTF-16）；nil = 放最後。套用後自動改回 nil
    @Binding var caretRequest: Int?
    var fontSize: CGFloat
    var maxLines: Int = 8
    /// 單按 Enter（沒有 Shift／Option）
    var onReturn: () -> Void
    /// 選單或右鍵的「貼上」：剪貼簿是圖片／檔案時由外面收成附件（回傳 true）
    var onPasteMedia: () -> Bool
    /// ↑↓ Tab Esc：回傳 true 表示已處理（@提及清單用）
    var onKey: (Key) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = FocusReportingTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.hasHorizontalScroller = false

        let tv = scroll.documentView as! NSTextView
        tv.delegate = context.coordinator
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.textContainerInset = NSSize(width: 0, height: 2)
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.font = .systemFont(ofSize: fontSize)
        tv.string = text
        context.coordinator.textView = tv
        (tv as? FocusReportingTextView)?.onFocusChange = { [weak coordinator = context.coordinator] focused in
            // 焦點變化可能發生在 SwiftUI 更新畫面途中，延後再回寫 binding
            DispatchQueue.main.async {
                guard let coordinator, coordinator.parent.isFocused != focused else { return }
                coordinator.parent.isFocused = focused
            }
        }
        (tv as? FocusReportingTextView)?.onPasteMedia = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onPasteMedia() ?? false
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = context.coordinator.textView else { return }
        if tv.font?.pointSize != fontSize { tv.font = .systemFont(ofSize: fontSize) }
        // 程式改了內容（帶入 @提及、插入表情、送出後清空、開始編輯）；輸入法選字中不要動
        if tv.string != text, !tv.hasMarkedText() {
            let len = (text as NSString).length
            let loc = min(max(caretRequest ?? len, 0), len)
            context.coordinator.programmatic = true
            tv.string = text
            tv.setSelectedRange(NSRange(location: loc, length: 0))
            tv.scrollRangeToVisible(tv.selectedRange())
            context.coordinator.programmatic = false
            DispatchQueue.main.async {
                caret = loc
                if caretRequest != nil { caretRequest = nil }
            }
        }
        if focusRequest {
            DispatchQueue.main.async {
                if let w = tv.window { w.makeFirstResponder(tv) }
                focusRequest = false
            }
        }
    }

    /// 高度：內容高度，最少一行、最多 maxLines 行
    /// 只量不改：不碰畫面上那個 NSTextView 的排版（改它會讓 SwiftUI 來回重排），
    /// 而且一律回傳明確尺寸——寬度照提議給（0 給 0、無限給無限），讓 HStack 能自由縮放
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        let font = NSFont.systemFont(ofSize: fontSize)
        let line = Self.lineHeight(font)
        let inset: CGFloat = 4 // textContainerInset 上下各 2
        let proposed = proposal.width ?? 300
        // 量高度用的寬度：提議是 0 或無限時，用目前實際寬度（還沒排版就用 300）
        let measureWidth = (proposed.isFinite && proposed > 1) ? proposed
            : (nsView.frame.width > 1 ? nsView.frame.width : 300)
        var used = line
        if !text.isEmpty {
            let rect = (text as NSString).boundingRect(
                with: NSSize(width: measureWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font]
            )
            used = ceil(rect.height)
            // 最後是換行時，量出來的高度不含空白的最後一行
            if text.hasSuffix("\n") { used += line }
        }
        let h = min(max(used, line), line * CGFloat(maxLines)) + inset
        return CGSize(width: proposed, height: ceil(h))
    }

    private static func lineHeight(_ font: NSFont) -> CGFloat {
        // 跟 NSTextView 實際排版用的行高一致（獨立的 layoutManager，不影響畫面上的）
        ceil(NSLayoutManager().defaultLineHeight(for: font))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextView
        weak var textView: NSTextView?
        /// updateNSView 正在改內容：別在 SwiftUI 更新畫面途中回寫 binding
        var programmatic = false

        init(_ parent: ComposerTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = textView, !tv.hasMarkedText() else { return }
            parent.text = tv.string
            parent.caret = tv.selectedRange().location
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !programmatic, let tv = textView, !tv.hasMarkedText() else { return }
            let loc = tv.selectedRange().location
            if parent.caret != loc { parent.caret = loc }
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                let mods = NSApp.currentEvent?.modifierFlags ?? []
                if mods.contains(.shift) || mods.contains(.option) {
                    textView.insertNewlineIgnoringFieldEditor(nil)
                } else {
                    parent.onReturn()
                }
                return true
            case #selector(NSResponder.moveUp(_:)):
                return parent.onKey(.up)
            case #selector(NSResponder.moveDown(_:)):
                return parent.onKey(.down)
            case #selector(NSResponder.insertTab(_:)):
                if parent.onKey(.tab) { return true }
                textView.window?.selectNextKeyView(nil)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                // 沒處理也吃掉：NSTextView 預設會跳出自動完成清單
                _ = parent.onKey(.escape)
                return true
            default:
                return false
            }
        }
    }
}

/// 會回報焦點變化的 NSTextView（取得／失去 first responder 時通知）
final class FocusReportingTextView: NSTextView {
    var onFocusChange: ((Bool) -> Void)?
    var onPasteMedia: (() -> Bool)?

    override func paste(_ sender: Any?) {
        if onPasteMedia?() == true { return }
        super.paste(sender)
    }

    /// 純文字輸入框遇到圖片，系統會把「貼上」變灰：有圖片／檔案時也要能按
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(NSText.paste(_:)), PasteboardMedia.isAvailable(.general) { return true }
        return super.validateUserInterfaceItem(item)
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocusChange?(true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { onFocusChange?(false) }
        return ok
    }
}
