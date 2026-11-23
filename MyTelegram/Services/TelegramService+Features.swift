import AppKit
import Foundation
import TDLibKit
import UniformTypeIdentifiers

/// 開聊天的請求（點通知、點 @提及），MainView 收到後切換到該聊天
extension Foundation.Notification.Name {
    static let openChat = Foundation.Notification.Name("MyTG.openChat")
    /// 再點一次已選取的聊天 → 該聊天捲到最新訊息（userInfo: chatId）
    static let scrollChatToBottom = Foundation.Notification.Name("MyTG.scrollChatToBottom")
}

extension TelegramService {
    // MARK: - A1 往上捲動載入更早訊息

    /// 從目前最舊的一則往前再載 50 則；載不到新的就標記為已到開頭
    // MARK: - 記憶體：離開聊天只保留最近的訊息；往上看時背景預抓更早的

    /// 離開聊天時保留：最近一週的訊息全部留，但最多 1000 則；一週內很少訊息也至少留最新 50 則
    static let keepMax = 1000
    static let keepMin = 50
    static let keepWindow: TimeInterval = 7 * 86400

    /// 依上面的規則修剪；被剪掉的更早訊息之後往上捲再從 TDLib 載入
    func trimHistory(chatId: Int64) {
        prefetchedOlder[chatId] = nil
        prefetchReachedStart.remove(chatId)
        guard let list = messages[chatId], list.count > Self.keepMin else { return }
        let weekAgo = Int(Date().timeIntervalSince1970 - Self.keepWindow)
        let inWeek = list.reversed().prefix { $0.date >= weekAgo }.count
        let keep = min(Self.keepMax, max(Self.keepMin, inWeek))
        guard list.count > keep else { return }
        messages[chatId] = Array(list.suffix(keep))
        reachedStart.remove(chatId)
        perfLog.notice("trim chat \(chatId, privacy: .public) \(list.count, privacy: .public) -> \(keep, privacy: .public) (week=\(inWeek, privacy: .public))")
    }

    /// 往上看訊息、或捲到離最新 500 則時呼叫：在背景先抓好下一批（不放進畫面，不影響捲動位置）
    func prefetchOlder(chatId: Int64) async {
        guard prefetchedOlder[chatId]?.isEmpty ?? true, !prefetchingOlder.contains(chatId),
              !prefetchReachedStart.contains(chatId), !reachedStart.contains(chatId),
              !loadingOlder.contains(chatId), let oldest = messages[chatId]?.first else { return }
        prefetchingOlder.insert(chatId)
        defer { prefetchingOlder.remove(chatId) }
        let start = ContinuousClock.now
        guard let res = try? await client.getChatHistory(
            chatId: chatId, fromMessageId: oldest.id, limit: 100, offset: 0, onlyLocal: false) else { return }
        // 抓的期間畫面可能已經載入了同一段：以畫面上最早那則為準過濾
        let first = messages[chatId]?.first?.id ?? oldest.id
        let batch = (res.messages ?? []).filter { $0.id < first }.sorted { $0.id < $1.id }
        if batch.isEmpty {
            prefetchReachedStart.insert(chatId)
        } else {
            prefetchedOlder[chatId] = batch
        }
        perfLog.notice("prefetch older chat \(chatId, privacy: .public) n=\(batch.count, privacy: .public) +\(Self.ms(since: start), privacy: .public)ms")
    }

    func loadOlder(chatId: Int64) async {
        guard !loadingOlder.contains(chatId), !reachedStart.contains(chatId),
              let oldest = messages[chatId]?.first else { return }
        // 背景已經預抓好：直接顯示，不用等網路
        if let buffered = prefetchedOlder.removeValue(forKey: chatId), !buffered.isEmpty {
            let fresh = buffered.filter { $0.id < oldest.id }
            if !fresh.isEmpty {
                messages[chatId] = fresh + (messages[chatId] ?? [])
                return
            }
        }
        if prefetchReachedStart.contains(chatId) {
            reachedStart.insert(chatId)
            return
        }
        loadingOlder.insert(chatId)
        defer { loadingOlder.remove(chatId) }

        let known = Set((messages[chatId] ?? []).map(\.id))
        var fresh: [Message] = []
        // TDLib 有時第一次只回本地快取的幾則，多試一次
        for _ in 0..<2 where fresh.isEmpty {
            do {
                let res = try await client.getChatHistory(
                    chatId: chatId, fromMessageId: oldest.id, limit: 50, offset: 0, onlyLocal: false
                )
                fresh = (res.messages ?? []).filter { !known.contains($0.id) }
            } catch {
                report(error)
                return
            }
        }
        guard !fresh.isEmpty else {
            reachedStart.insert(chatId)
            return
        }
        var merged = Dictionary(uniqueKeysWithValues: (messages[chatId] ?? []).map { ($0.id, $0) })
        for m in fresh { merged[m.id] = m }
        messages[chatId] = merged.values.sorted { $0.id < $1.id }
    }

    // MARK: - A2 傳送圖片／檔案

    /// 依序送出檔案：圖片用「照片」送（會壓縮、可預覽），其他用「檔案」送。說明文字附在第一個。
    func sendFiles(_ urls: [URL], caption: String, to chatId: Int64, replyTo: Int64?) async {
        let text = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        for (i, url) in urls.enumerated() {
            let cap = (i == 0 && !text.isEmpty) ? FormattedText(entities: [], text: text) : nil
            let content: InputMessageContent
            if let photo = Self.preparePhoto(url) {
                content = .inputMessagePhoto(InputMessagePhoto(
                    caption: cap, hasSpoiler: false,
                    photo: InputPhoto(
                        addedStickerFileIds: [], height: photo.height,
                        photo: .inputFileLocal(InputFileLocal(path: photo.path)),
                        thumbnail: nil, video: nil, width: photo.width
                    ),
                    selfDestructType: nil, showCaptionAboveMedia: false
                ))
            } else {
                content = .inputMessageDocument(InputMessageDocument(
                    caption: cap,
                    document: InputDocument(
                        disableContentTypeDetection: false,
                        document: .inputFileLocal(InputFileLocal(path: url.path)),
                        thumbnail: nil
                    )
                ))
            }
            let reply = (i == 0 ? replyTo : nil).map {
                InputMessageReplyTo.inputMessageReplyToMessage(
                    InputMessageReplyToMessage(checklistTaskId: 0, messageId: $0, pollOptionId: "", quote: nil)
                )
            }
            do {
                let sent = try await client.sendMessage(
                    chatId: chatId, inputMessageContent: content, options: nil,
                    replyMarkup: nil, replyTo: reply, topicId: nil
                )
                appendIfLoaded(sent)
            } catch {
                report(error)
            }
        }
    }

    /// 剪貼簿裡的圖片（截圖）存成暫存 PNG 後回傳路徑
    static func writePastedImage(_ image: NSImage) -> URL? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        let url = uploadDir().appendingPathComponent("paste-\(UUID().uuidString).png")
        do { try png.write(to: url); return url } catch { return nil }
    }

    /// 可以當「照片」送的就回傳（路徑、寬、高）；JPEG／PNG 直接用，HEIC／TIFF／WebP 等先轉成 JPEG
    private static func preparePhoto(_ url: URL) -> (path: String, width: Int, height: Int)? {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()),
              type.conforms(to: .image), !type.conforms(to: .gif) else { return nil }
        guard let rep = NSImageRep(contentsOf: url) else { return nil }
        let w = rep.pixelsWide, h = rep.pixelsHigh
        guard w > 0, h > 0 else { return nil }
        if type.conforms(to: .jpeg) || type.conforms(to: .png) {
            return (url.path, w, h)
        }
        guard let image = NSImage(contentsOf: url), let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let jpg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) else { return nil }
        let out = uploadDir().appendingPathComponent("\(UUID().uuidString).jpg")
        do { try jpg.write(to: out) } catch { return nil }
        return (out.path, w, h)
    }

    /// App 沙盒內的暫存上傳資料夾
    private static func uploadDir() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MyTG-uploads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func appendIfLoaded(_ m: Message) {
        if messages[m.chatId] != nil, !(messages[m.chatId]!.contains { $0.id == m.id }) {
            messages[m.chatId]!.append(m)
        }
    }

    // MARK: - A3 通知

    /// 請 TDLib 送出通知更新（它會依各聊天的靜音、@提及設定判斷要不要通知）
    func enableNotifications() async {
        NotificationManager.shared.requestAuthorization()
        _ = try? await client.setOption(
            name: "notification_group_count_max",
            value: .optionValueInteger(OptionValueInteger(value: 10))
        )
    }

    // MARK: - A4 點 @提及

    /// 點 @username：找到公開聊天後打開
    func openUsername(_ username: String) async {
        do {
            let chat = try await client.searchPublicChat(username: username)
            NotificationCenter.default.post(name: .openChat, object: nil, userInfo: ["chatId": chat.id])
        } catch { report(error) }
    }

    /// 點沒有 username 的提及（只有 user id）：開對方的私聊
    func openUser(_ userId: Int64) async {
        do {
            let chat = try await client.createPrivateChat(force: false, userId: userId)
            NotificationCenter.default.post(name: .openChat, object: nil, userInfo: ["chatId": chat.id])
        } catch { report(error) }
    }
}
