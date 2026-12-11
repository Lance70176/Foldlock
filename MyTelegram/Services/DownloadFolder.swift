import AppKit
import Foundation

/// 下載資料夾（設定 → 一般 → 下載）：「另存為…」「儲存圖片…」預設存到這裡。
/// 預設是系統的「下載項目」；使用者可以改選任何資料夾（沙盒下用 security-scoped bookmark 記住存取權）。
/// 「每次都詢問儲存位置」開著（預設）時仍會跳出儲存面板，只是從這個資料夾開始；關掉就直接存進去。
enum DownloadFolder {
    static let bookmarkKey = "download.folderBookmark"
    static let askKey = "download.askEachTime"

    static var askEachTime: Bool {
        UserDefaults.standard.object(forKey: askKey) as? Bool ?? true
    }

    /// 系統的「下載項目」。沙盒裡 NSHomeDirectory() 是容器，要從 passwd 拿真正的家目錄
    static var systemDownloads: URL {
        URL(fileURLWithPath: realHome).appendingPathComponent("Downloads", isDirectory: true)
    }

    /// 使用者自選的資料夾；沒選過、或資料夾已不存在（bookmark 解不開）就是 nil
    static var custom: URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope,
                                 relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale { try? store(url) } // 資料夾被搬移／改名：重新產生 bookmark
        return url
    }

    static var current: URL { custom ?? systemDownloads }

    /// 設定頁顯示用：家目錄縮寫成 ~
    static var displayPath: String {
        let path = current.path
        return path.hasPrefix(realHome) ? "~" + path.dropFirst(realHome.count) : path
    }

    /// 跳出選擇資料夾的面板；有選才回傳 true
    @MainActor
    @discardableResult
    static func choose() -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = current
        panel.prompt = L("選擇")
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do { try store(url); return true } catch { return false }
    }

    /// 改回系統的「下載項目」
    static func reset() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
    }

    /// 決定要存到哪：要詢問就跳儲存面板（從下載資料夾開始），不詢問就回傳下載資料夾裡不重複的檔名。
    /// 使用者取消回傳 nil。
    @MainActor
    static func destination(suggestedName: String) -> URL? {
        let folder = current
        guard askEachTime else { return uniqueURL(in: folder, name: suggestedName) }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        panel.canCreateDirectories = true
        panel.directoryURL = folder
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// 把檔案複製到 dest（destination(suggestedName:) 的結果）；已存在就覆蓋（面板已經問過了）
    static func copy(_ src: URL, to dest: URL) throws {
        let folder = custom
        let scoped = folder?.startAccessingSecurityScopedResource() ?? false
        defer { if scoped { folder?.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        try? fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: dest)
        try fm.copyItem(at: src, to: dest)
    }

    // MARK: - 內部

    private static var realHome: String {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir { return String(cString: dir) }
        return NSHomeDirectory()
    }

    private static func store(_ url: URL) throws {
        let data = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }

    /// 同名檔案已存在就加「 (2)」「 (3)」…
    private static func uniqueURL(in folder: URL, name: String) -> URL {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let safe = name.replacingOccurrences(of: "/", with: "_")
        var url = folder.appendingPathComponent(safe.isEmpty ? "file" : safe)
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        var n = 2
        while fm.fileExists(atPath: url.path) {
            let candidate = ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
            url = folder.appendingPathComponent(candidate)
            n += 1
        }
        return url
    }
}
