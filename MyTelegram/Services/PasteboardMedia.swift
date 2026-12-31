import AppKit

/// 剪貼簿裡有沒有可以當附件送的東西（檔案、圖片）
enum PasteboardMedia {
    /// 檔案回傳原路徑；圖片存成暫存 PNG。應該當文字貼上時回傳空陣列
    @MainActor static func read(_ pb: NSPasteboard) -> [URL] {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty { return urls }
        guard prefersImage(pb), let img = NSImage(pasteboard: pb),
              let url = TelegramService.writePastedImage(img) else { return [] }
        return [url]
    }

    /// 只看有沒有，不真的讀圖（選單驗證用）
    static func isAvailable(_ pb: NSPasteboard) -> Bool {
        pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) || prefersImage(pb)
    }

    /// 圖片常常附帶文字（網址、檔名、替代文字，甚至空字串），這時要貼的是圖片；
    /// 但 Word、Excel 拷貝文字時也會附一張預覽圖，它們一定有 RTF，這種照樣貼文字
    static func prefersImage(_ pb: NSPasteboard) -> Bool {
        guard NSImage.canInit(with: pb) else { return false }
        let text = pb.string(forType: .string) ?? ""
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        return pb.availableType(from: [.rtf, .rtfd]) == nil
    }
}
