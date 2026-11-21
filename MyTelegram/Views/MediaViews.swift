import AppKit
import SwiftUI
import TDLibKit

/// 記憶體圖片快取：列表捲動時不必每次重新從磁碟解碼
enum ImageCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 400
        return c
    }()

    static func image(atPath path: String) -> NSImage? {
        if let hit = cache.object(forKey: path as NSString) { return hit }
        guard let img = NSImage(contentsOfFile: path) else { return nil }
        cache.setObject(img, forKey: path as NSString)
        return img
    }

    static func image(minithumbnail: Minithumbnail?) -> NSImage? {
        guard let m = minithumbnail else { return nil }
        return NSImage(data: m.data)
    }
}

/// 「儲存的訊息」專用頭像：藍色圓底＋白色書籤
struct SavedMessagesAvatar: View {
    var size: CGFloat = 40

    var body: some View {
        Circle()
            .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.67, blue: 0.98),
                                          Color(red: 0.16, green: 0.47, blue: 0.90)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(
                Image(systemName: "bookmark.fill")
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(.white)
            )
            .frame(width: size, height: size)
    }
}

/// 圓形頭像：有照片就顯示照片（需要時自動下載），沒有就顯示彩色字母
struct Avatar: View {
    @EnvironmentObject private var telegram: TelegramService
    let title: String
    let id: Int64
    var photo: File? = nil
    var minithumbnail: Minithumbnail? = nil
    var size: CGFloat = 40

    /// 跟官方一樣：使用者取「名字首字＋姓氏首字」（Louis DB → LD、【运维】甘 道夫 → 【道）；群組取第一個字
    private var initialsText: String {
        if id > 0, let u = telegram.users[id] {
            let s = [u.firstName.first, u.lastName.first].compactMap { $0 }.map(String.init).joined().uppercased()
            if !s.isEmpty { return s }
        }
        return String(title.first ?? "?").uppercased()
    }


    var body: some View {
        Group {
            if let path = telegram.localPath(for: photo), let img = ImageCache.image(atPath: path) {
                Image(nsImage: img).resizable().scaledToFill()
            } else if let img = ImageCache.image(minithumbnail: minithumbnail) {
                Image(nsImage: img).resizable().scaledToFill().blur(radius: 2)
            } else {
                // L6／M3：跟官方一樣用 Telegram 指定的顏色；首字母去掉括號符號、英文取兩個字母
                let initials = initialsText
                Circle()
                    .fill(PeerColor.avatarGradient(telegram.peerColorIndex(id: id)))
                    .overlay(
                        Text(initials)
                            .font(.system(size: size * (initials.count > 1 ? 0.36 : 0.42), weight: .semibold))
                            .foregroundStyle(.white)
                    )
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .onAppear { telegram.download(photo, priority: 1) }
        .onChange(of: photo?.id) { _, _ in telegram.download(photo, priority: 1) }
    }
}

/// macOS 的 NSImage 能直接解碼的縮圖格式（mpeg4 / tgs / webm 不行，改用 minithumbnail）
private func isDecodable(_ format: ThumbnailFormat) -> Bool {
    switch format {
    case .thumbnailFormatJpeg, .thumbnailFormatPng, .thumbnailFormatWebp, .thumbnailFormatGif: return true
    default: return false
    }
}

/// 依原始尺寸等比縮進 maxW × maxH（不放大）
private func fit(width: Int, height: Int, maxW: CGFloat, maxH: CGFloat) -> CGSize {
    let w = CGFloat(max(width, 1)), h = CGFloat(max(height, 1))
    let scale = min(maxW / w, maxH / h, 1)
    return CGSize(width: max(80, (w * scale).rounded()), height: max(60, (h * scale).rounded()))
}

/// 影片／GIF／圓形影片的縮圖：顯示縮圖＋播放鍵或 GIF 標籤＋長度；點一下下載並用系統播放器開啟
struct VideoThumbView: View {
    enum Kind { case video(duration: Int), gif, round(duration: Int) }

    @EnvironmentObject private var telegram: TelegramService
    let kind: Kind
    let thumbnail: Thumbnail?
    let minithumbnail: Minithumbnail?
    let file: File
    let width: Int
    let height: Int
    /// GIF 的 mime：image/gif 是真正的 gif（用 NSImageView 播），其他是 mp4
    var mimeType: String = ""

    @AppStorage(Autoplay.gifKey) private var autoGif = true
    @AppStorage(Autoplay.videoKey) private var autoVideo = true
    /// D1：畫面上看得到才播放，滑出去就釋放播放器
    @State private var visible = false

    private var isRound: Bool { if case .round = kind { return true } else { return false } }
    private var isGif: Bool { if case .gif = kind { return true } else { return false } }

    /// 這則要不要自動播放（GIF 看設定；影片另外限制大小）
    private var autoplay: Bool {
        if isGif { return autoGif }
        return autoVideo && Int64(max(file.size, file.expectedSize)) <= Autoplay.maxVideoBytes
    }

    /// 已下載完成的本機路徑（自動播放用）
    private var playablePath: String? {
        guard autoplay, visible else { return nil }
        return telegram.localPath(for: file)
    }

    private var displaySize: CGSize {
        isRound ? CGSize(width: 200, height: 200)
            : fit(width: width, height: height, maxW: 320, maxH: 360)
    }

    private var thumbPath: String? {
        guard let t = thumbnail, isDecodable(t.format) else { return nil }
        return telegram.localPath(for: t.file)
    }

    private var downloading: Bool { telegram.openingFiles.contains(file.id) }

    var body: some View {
        ZStack {
            if let thumbPath, let img = ImageCache.image(atPath: thumbPath) {
                Image(nsImage: img).resizable().scaledToFill()
            } else if let img = ImageCache.image(minithumbnail: minithumbnail) {
                Image(nsImage: img).resizable().scaledToFill().blur(radius: 6)
            } else {
                Color.black.opacity(0.6)
            }

            // D1：下載完成且看得到 → 疊上靜音循環播放
            if let playablePath {
                if mimeType == "image/gif" {
                    AnimatedImageView(path: playablePath)
                } else {
                    InlineVideoPlayer(path: playablePath)
                }
            }

            // 中央：播放鍵 / 下載中（自動播放中就不擋畫面）
            if playablePath == nil || downloading {
                Group {
                    if downloading {
                        ProgressView().controlSize(.regular).tint(.white)
                    } else if isGif {
                        EmptyView()
                    } else {
                        Image(systemName: "play.fill").font(.system(size: 22)).foregroundStyle(.white)
                    }
                }
                .frame(width: 52, height: 52)
                .background(Circle().fill(.black.opacity(downloadingOrPlayable ? 0.45 : 0)))
            }

            // 左上角：長度或 GIF 標籤
            VStack {
                HStack(spacing: 4) {
                    Text(label)
                        .font(.caption2.monospacedDigit().bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(.black.opacity(0.5)))
                    // 影片自動播放是靜音的：提示點開才有聲音
                    if playablePath != nil && !isGif {
                        Image(systemName: "speaker.slash.fill")
                            .font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                            .padding(4)
                            .background(Circle().fill(.black.opacity(0.5)))
                    }
                    Spacer()
                }
                Spacer()
            }
            .padding(8)
            .opacity(isRound ? 0 : 1)
        }
        .frame(width: displaySize.width, height: displaySize.height)
        .clipShape(isRound ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 10)))
        .contentShape(Rectangle())
        .onTapGesture { telegram.open(file) }
        .help(downloading ? L("下載中…") : (isGif ? L("點一下播放") : L("點一下播放（有聲音）")))
        .onAppear {
            visible = true
            if let t = thumbnail, isDecodable(t.format) { telegram.download(t.file, priority: 16) }
            if autoplay { telegram.download(file, priority: 8) }
        }
        .onDisappear { visible = false }
    }

    private var downloadingOrPlayable: Bool {
        if downloading { return true }
        if case .gif = kind { return false }
        return true
    }

    private var label: String {
        switch kind {
        case .gif: return "GIF"
        case .video(let d), .round(let d): return String(format: "%d:%02d", d / 60, d % 60)
        }
    }
}

/// 貼圖：靜態 webp 直接顯示原圖；D2 動態貼圖（tgs → Lottie、webm → 自製 VP9 解碼）在看得到時播放，
/// 下載完成前先顯示縮圖；都沒有就顯示 emoji
struct StickerView: View {
    @EnvironmentObject private var telegram: TelegramService
    let sticker: Sticker
    var maxSide: CGFloat = 160
    /// 貼圖面板裡的小縮圖不播（一次幾十張太耗資源）
    var animate = true
    @AppStorage(Autoplay.stickerKey) private var autoSticker = true
    @State private var visible = false

    private enum Animated { case tgs, webm }
    private var animatedKind: Animated? {
        switch sticker.format {
        case .stickerFormatTgs: return .tgs
        case .stickerFormatWebm: return .webm
        default: return nil
        }
    }

    /// 動態貼圖本體已下載、要播放 → 回傳路徑
    private var animatedPath: String? {
        guard animate, autoSticker, visible, animatedKind != nil else { return nil }
        return telegram.localPath(for: sticker.sticker)
    }

    private var size: CGSize {
        let w = CGFloat(max(sticker.width, 1)), h = CGFloat(max(sticker.height, 1))
        let scale = maxSide / max(w, h)
        return CGSize(width: w * scale, height: h * scale)
    }

    /// 要顯示的檔案：webp 貼圖用本體，否則用可解碼的縮圖
    private var displayFile: File? {
        if case .stickerFormatWebp = sticker.format { return sticker.sticker }
        if let t = sticker.thumbnail, isDecodable(t.format) { return t.file }
        return nil
    }

    var body: some View {
        Group {
            if let animatedPath {
                switch animatedKind {
                case .tgs?: LottieStickerView(path: animatedPath)
                default: WebMStickerView(path: animatedPath)
                }
            } else if let path = telegram.localPath(for: displayFile), let img = ImageCache.image(atPath: path) {
                Image(nsImage: img).resizable().scaledToFit()
            } else {
                Text(sticker.emoji.isEmpty ? "🖼" : sticker.emoji)
                    .font(.system(size: maxSide * 0.55))
                    .opacity(displayFile == nil ? 1 : 0.35)
            }
        }
        .frame(width: size.width, height: size.height)
        .onAppear {
            visible = true
            telegram.download(displayFile, priority: 16)
            if animate && autoSticker && animatedKind != nil { telegram.download(sticker.sticker, priority: 12) }
        }
        .onDisappear { visible = false }
        .help(sticker.emoji)
    }
}

/// 訊息中的照片：先顯示模糊縮圖，下載完成後換成清晰圖；點一下開 App 內的圖片檢視器
struct PhotoView: View {
    @EnvironmentObject private var telegram: TelegramService
    let photo: Photo
    var maxWidth: CGFloat = 320
    var maxHeight: CGFloat = 360
    /// 點圖片時呼叫（聊天室會開圖片檢視器）；沒給就用「預覽程式」開
    var onOpen: (() -> Void)? = nil

    /// 選夠清楚又不過大的尺寸：最長邊 ≥ 640 的最小一張，否則用最大那張
    private var size: PhotoSize? {
        let sorted = photo.sizes.sorted { $0.width * $0.height < $1.width * $1.height }
        return sorted.first { max($0.width, $0.height) >= 640 } ?? sorted.last
    }

    /// 依原圖比例縮進 maxWidth × maxHeight（泡泡模式用來讓說明文字寬度對齊照片，P3）
    static func displaySize(of photo: Photo, maxWidth: CGFloat, maxHeight: CGFloat, actual: CGSize? = nil) -> CGSize {
        let largest = photo.sizes.max { $0.width * $0.height < $1.width * $1.height }
        var w = CGFloat(largest?.width ?? photo.minithumbnail?.width ?? 4)
        var h = CGFloat(largest?.height ?? photo.minithumbnail?.height ?? 3)
        // 已載入的圖片比例最準（P2：避免用錯尺寸資訊造成裁切）
        if let a = actual, a.width > 0, a.height > 0 { h = w * a.height / a.width }
        guard w > 0, h > 0 else { return CGSize(width: maxWidth, height: maxWidth * 0.75) }
        let scale = min(maxWidth / w, maxHeight / h, 1) // 等比縮小，不放大小圖
        w = max(80, (w * scale).rounded()); h = max(60, (h * scale).rounded())
        return CGSize(width: w, height: h)
    }

    private func displaySize(actual: CGSize?) -> CGSize {
        Self.displaySize(of: photo, maxWidth: maxWidth, maxHeight: maxHeight, actual: actual)
    }

    private var path: String? { telegram.localPath(for: size?.photo) }

    var body: some View {
        let img = path.flatMap { ImageCache.image(atPath: $0) }
        let box = displaySize(actual: img?.size)
        ZStack {
            if let img {
                // P2：完整顯示，不裁切
                Image(nsImage: img).resizable().interpolation(.high).scaledToFit()
            } else {
                if let thumb = ImageCache.image(minithumbnail: photo.minithumbnail) {
                    Image(nsImage: thumb).resizable().scaledToFill().blur(radius: 8)
                } else {
                    Color.secondary.opacity(0.15)
                }
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: box.width, height: box.height)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .onTapGesture {
            if let onOpen { onOpen() }
            else if let path { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
        }
        .help(L("點一下開啟原圖"))
        .onAppear { telegram.download(size?.photo, priority: 16) }
    }
}

/// App 內圖片檢視器：黑底全畫面、縮放（雙擊／觸控板捏合）、← → 切換同一聊天的圖片、
/// 儲存、用預覽程式開啟；Esc 關閉
struct PhotoViewer: View {
    @EnvironmentObject private var telegram: TelegramService
    /// 這個聊天裡所有的圖片訊息（舊→新）
    let photos: [Message]
    @Binding var currentId: Int64?

    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero

    private var index: Int? { photos.firstIndex { $0.id == currentId } }
    private var message: Message? { index.map { photos[$0] } }

    private var photo: Photo? {
        if case .messagePhoto(let p)? = message?.content { return p.photo }
        return nil
    }

    private var caption: String {
        if case .messagePhoto(let p)? = message?.content { return p.caption.text }
        return ""
    }

    /// 原圖（最大尺寸）
    private var largest: PhotoSize? {
        photo?.sizes.max { $0.width * $0.height < $1.width * $1.height }
    }

    /// 原圖還沒下載完時，先用已有的較小尺寸頂著
    private var bestAvailablePath: String? {
        guard let photo else { return nil }
        if let p = telegram.localPath(for: largest?.photo) { return p }
        return photo.sizes
            .sorted { $0.width * $0.height > $1.width * $1.height }
            .lazy.compactMap { telegram.localPath(for: $0.photo) }.first
    }

    private var fullDownloaded: Bool { telegram.localPath(for: largest?.photo) != nil }

    var body: some View {
        ZStack {
            Color.black.opacity(0.92).ignoresSafeArea()
                .onTapGesture { close() }

            if let path = bestAvailablePath, let img = ImageCache.image(atPath: path) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .offset(offset)
                    .padding(40)
                    .gesture(magnify.simultaneously(with: drag))
                    .onTapGesture(count: 2) { toggleZoom() }
            } else if let thumb = ImageCache.image(minithumbnail: photo?.minithumbnail) {
                Image(nsImage: thumb).resizable().scaledToFit().blur(radius: 12).padding(40)
            }

            if !fullDownloaded {
                ProgressView().controlSize(.large).tint(.white)
            }

            chrome
        }
        .onAppear(perform: prepare)
        .onChange(of: currentId) { _, _ in
            resetZoom()
            prepare()
        }
        .background(shortcuts)
    }

    // MARK: - 上下方資訊列與按鈕

    private var chrome: some View {
        VStack {
            HStack(spacing: 14) {
                if let message {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(message.isOutgoing ? L("你") : telegram.senderAvatar(of: message).title)
                            .font(.headline)
                        Text(message.dateValue, format: .dateTime.year().month().day().hour().minute())
                            .font(.caption)
                            .opacity(0.7)
                    }
                }
                Spacer()
                if let index {
                    Text("\(index + 1) / \(photos.count)").font(.callout.monospacedDigit()).opacity(0.8)
                }
                toolbarButton("square.and.arrow.down", L("儲存圖片…"), save).disabled(!fullDownloaded)
                toolbarButton("arrow.up.forward.app", L("用預覽程式開啟"), openExternally).disabled(bestAvailablePath == nil)
                toolbarButton("xmark", L("關閉"), close)
            }
            .padding(16)
            .background(LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom))

            Spacer()

            HStack {
                navButton("chevron.left", enabled: (index ?? 0) > 0) { step(-1) }
                Spacer()
                if !caption.isEmpty {
                    Text(caption)
                        .multilineTextAlignment(.center)
                        .lineLimit(4)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.5)))
                }
                Spacer()
                navButton("chevron.right", enabled: (index ?? 0) < photos.count - 1) { step(1) }
            }
            .padding(20)
        }
        .foregroundStyle(.white)
    }

    private func toolbarButton(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold)).frame(width: 30, height: 30)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func navButton(_ icon: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(Circle().fill(.white.opacity(0.15)))
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0)
        .disabled(!enabled)
    }

    /// 鍵盤：← → 切換、Esc 關閉、⌘S 儲存（隱藏按鈕承接快捷鍵）
    /// Esc／←／→ 用視窗層級的按鍵攔截：輸入框有焦點時 SwiftUI 的 keyboardShortcut 收不到 Esc，
    /// 而且方向鍵會被輸入框拿去移游標
    private var shortcuts: some View {
        ZStack {
            Button("") { save() }.keyboardShortcut("s", modifiers: .command)
                .opacity(0)
                .allowsHitTesting(false)
            WindowKeyMonitor { event in
                guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
                switch event.keyCode {
                case 53: close()            // Esc
                case 123: step(-1)          // ←
                case 124: step(1)           // →
                default: return false
                }
                return true
            }
            .frame(width: 0, height: 0)
        }
    }

    // MARK: - 縮放

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { v in scale = min(max(baseScale * v.magnification, 1), 6) }
            .onEnded { _ in
                baseScale = scale
                if scale <= 1.01 { resetZoom() }
            }
    }

    private var drag: some Gesture {
        DragGesture()
            .onChanged { v in
                guard scale > 1 else { return }
                offset = CGSize(width: baseOffset.width + v.translation.width,
                                height: baseOffset.height + v.translation.height)
            }
            .onEnded { _ in baseOffset = offset }
    }

    private func toggleZoom() {
        withAnimation(.easeOut(duration: 0.2)) {
            if scale > 1 { resetZoom() } else { scale = 2.5; baseScale = 2.5 }
        }
    }

    private func resetZoom() {
        scale = 1; baseScale = 1; offset = .zero; baseOffset = .zero
    }

    // MARK: - 動作

    private func prepare() {
        telegram.download(largest?.photo, priority: 32)
        // 預先下載左右兩張，切換時比較快
        if let i = index {
            for j in [i - 1, i + 1] where photos.indices.contains(j) {
                if case .messagePhoto(let p) = photos[j].content,
                   let big = p.photo.sizes.max(by: { $0.width * $0.height < $1.width * $1.height }) {
                    telegram.download(big.photo, priority: 8)
                }
            }
        }
    }

    private func step(_ delta: Int) {
        guard let i = index, photos.indices.contains(i + delta) else { return }
        currentId = photos[i + delta].id
    }

    private func close() { currentId = nil }

    private func openExternally() {
        if let path = bestAvailablePath { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
    }

    private func save() {
        guard fullDownloaded, let path = bestAvailablePath else { return }
        let src = URL(fileURLWithPath: path)
        let panel = NSSavePanel()
        let ext = src.pathExtension.isEmpty ? "jpg" : src.pathExtension
        panel.nameFieldStringValue = "Foldlock-\(message?.id ?? 0).\(ext)"
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let dest = panel.url {
            try? FileManager.default.removeItem(at: dest)
            do { try FileManager.default.copyItem(at: src, to: dest) }
            catch { telegram.lastError = error.localizedDescription }
        }
    }
}

/// 這個 view 所在視窗的按鍵攔截（App 層級 local monitor，只處理同一個視窗的 keyDown）。
/// handler 回傳 true 表示已處理、事件不再往下傳（例如不讓輸入框收到 Esc／方向鍵）。
/// view 離開畫面時自動移除。
struct WindowKeyMonitor: NSViewRepresentable {
    let handler: (NSEvent) -> Bool

    func makeNSView(context: Context) -> MonitorView {
        let v = MonitorView()
        v.handler = handler
        return v
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        nsView.handler = handler
    }

    final class MonitorView: NSView {
        var handler: ((NSEvent) -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let win = self.window, event.window === win, win.isKeyWindow,
                      let handler = self.handler else { return event }
                return handler(event) ? nil : event
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}
