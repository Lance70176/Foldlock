import AppKit
import SwiftUI

/// 聊天輸入框：隨內容長高到 maxLines 行，超過就在框內捲動（有捲軸、滑鼠／觸控板可捲）。
/// SwiftUI 的 TextField(axis: .vertical) 在 macOS 超過行數後不能用滾輪捲，所以改用 NSTextView。
struct ComposerTextView: NSViewRepresentable {
    enum Key { case up, down, tab, escape }

    @Binding var text: String
    /// 設成 true → 讓輸入框取得焦點，完成後自動改回 false
    @Binding var focusRequest: Bool
    var fontSize: CGFloat
    var maxLines: Int = 8
    /// 單按 Enter（沒有 Shift／Option）
    var onReturn: () -> Void
    /// ↑↓ Tab Esc：回傳 true 表示已處理（@提及清單用）
    var onKey: (Key) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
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
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = context.coordinator.textView else { return }
        if tv.font?.pointSize != fontSize { tv.font = .systemFont(ofSize: fontSize) }
        // 程式改了內容（帶入 @提及、插入表情、送出後清空、開始編輯）；輸入法選字中不要動
        if tv.string != text, !tv.hasMarkedText() {
            tv.string = text
            tv.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            tv.scrollRangeToVisible(tv.selectedRange())
        }
        if focusRequest {
            DispatchQueue.main.async {
                if let w = tv.window { w.makeFirstResponder(tv) }
                focusRequest = false
            }
        }
    }

    /// 高度：內容高度，最少一行、最多 maxLines 行
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let tv = context.coordinator.textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return nil }
        let width = proposal.width ?? nsView.frame.width
        guard width > 0, width.isFinite else { return nil }
        tc.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        lm.ensureLayout(for: tc)
        let font = tv.font ?? .systemFont(ofSize: fontSize)
        let line = lm.defaultLineHeight(for: font)
        let inset = tv.textContainerInset.height * 2
        var used = lm.usedRect(for: tc).height
        // 最後是換行時 usedRect 不含空白的最後一行
        if tv.string.hasSuffix("\n") { used += line }
        let h = min(max(used, line), line * CGFloat(maxLines)) + inset
        return CGSize(width: width, height: ceil(h))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextView
        weak var textView: NSTextView?

        init(_ parent: ComposerTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = textView, !tv.hasMarkedText() else { return }
            parent.text = tv.string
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
