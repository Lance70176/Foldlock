import AppKit
import SwiftUI
import TDLibKit
import Translation

/// 可以在圖片檢視器裡看的訊息：照片，或以「檔案」傳送的圖片（截圖、原圖）
struct ViewableImage {
    /// 原圖
    let file: File
    /// 原圖下載完成前先頂著的較小尺寸（大→小）
    let previews: [File]
    let minithumbnail: Minithumbnail?
    let caption: String
    /// 另存時預設的檔名
    let name: String

    private static let extensions: Set<String> = ["jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "tif", "tiff", "bmp"]

    init?(_ message: Message) {
        switch message.content {
        case .messagePhoto(let p):
            let sorted = p.photo.sizes.sorted { $0.width * $0.height > $1.width * $1.height }
            guard let big = sorted.first else { return nil }
            file = big.photo
            previews = sorted.dropFirst().map(\.photo)
            minithumbnail = p.photo.minithumbnail
            caption = p.caption.text
            name = "Foldlock-\(message.id).jpg"
        case .messageDocument(let d):
            let doc = d.document
            // 只看副檔名：SVG、PSD 這類 image/* 檢視器不一定能解碼，照舊交給系統 App
            guard Self.extensions.contains((doc.fileName as NSString).pathExtension.lowercased()) else { return nil }
            file = doc.document
            previews = doc.thumbnail.flatMap { isDecodable($0.format) ? [$0.file] : nil } ?? []
            minithumbnail = doc.minithumbnail
            caption = d.caption.text
            name = doc.fileName
        default:
            return nil
        }
    }
}

/// App 內圖片檢視器：黑底全畫面、縮放（按鈕／雙擊／觸控板捏合）、旋轉、← → 切換同一聊天的圖片、
/// 儲存、轉傳、用預覽程式開啟；圖片上按右鍵有更多功能；Esc 關閉
struct PhotoViewer: View {
    @EnvironmentObject private var telegram: TelegramService
    /// 這個聊天裡所有的圖片訊息（舊→新）
    let photos: [Message]
    @Binding var currentId: Int64?
    /// 右鍵「顯示訊息」：關閉檢視器並捲到那則
    let onShowInChat: (Int64) -> Void

    private static let zoomRange: ClosedRange<CGFloat> = 0.5...6

    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero
    /// 逆時針轉了幾個 90°（持續累加，動畫才會一直往同方向轉）
    @State private var quarterTurns = 0

    @State private var props: MessageProperties?
    @State private var showForward = false
    /// 辨識文字、摳圖進行中
    @State private var working = false
    @State private var translateText = ""
    @State private var showTranslation = false
    /// 做好、等使用者確認才送出的貼圖
    @State private var sticker: ImageTools.StickerFile?

    private var index: Int? { photos.firstIndex { $0.id == currentId } }
    private var message: Message? { index.map { photos[$0] } }
    private var item: ViewableImage? { message.flatMap(ViewableImage.init) }

    /// 原圖還沒下載完時，先用已有的較小尺寸頂著
    private var bestAvailablePath: String? {
        guard let item else { return nil }
        return telegram.localPath(for: item.file)
            ?? item.previews.lazy.compactMap { telegram.localPath(for: $0) }.first
    }

    private var fullPath: String? { telegram.localPath(for: item?.file) }
    /// 聊天禁止儲存內容時，儲存、拷貝、做貼圖都不開放（查到屬性之前先當可以，跟訊息選單一致）
    private var canSave: Bool { props?.canBeSaved ?? true }

    var body: some View {
        ZStack {
            Color.black.opacity(0.92).ignoresSafeArea()
                .onTapGesture { close() }

            GeometryReader { geo in
                picture(in: CGSize(width: max(geo.size.width - 80, 1), height: max(geo.size.height - 130, 1)))
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }

            if fullPath == nil || working {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large).tint(.white)
                    // 系統第一次用到辨識模型時要先編譯，可能要等一分鐘左右，之後就快了
                    if working { Text(L("處理中…第一次使用會比較久")).font(.callout).foregroundStyle(.white) }
                }
                .padding(20)
                .background(RoundedRectangle(cornerRadius: 12).fill(.black.opacity(working ? 0.6 : 0)))
                .allowsHitTesting(false)
            }

            chrome

            if let sticker { stickerConfirm(sticker) }
        }
        .onAppear(perform: prepare)
        .onChange(of: currentId) { _, _ in
            resetZoom()
            quarterTurns = 0
            sticker = nil
            prepare()
        }
        .task(id: currentId) {
            props = nil
            guard let message else { return }
            let p = await telegram.properties(of: message)
            if !Task.isCancelled { props = p }
        }
        .background(shortcuts)
    }

    // MARK: - 圖片

    @ViewBuilder
    private func picture(in box: CGSize) -> some View {
        // 轉 90° 時寬高對調，轉完仍然剛好放進畫面
        let sideways = quarterTurns % 2 != 0
        let fitted = sideways ? CGSize(width: box.height, height: box.width) : box
        if let path = bestAvailablePath, let img = ImageCache.image(atPath: path) {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .contentShape(Rectangle())
                .frame(maxWidth: fitted.width, maxHeight: fitted.height)
                .rotationEffect(.degrees(Double(quarterTurns) * -90))
                .scaleEffect(scale)
                .offset(offset)
                .gesture(magnify.simultaneously(with: drag))
                .onTapGesture(count: 2) { toggleZoom() }
                .contextMenu { imageMenu }
                .translationPresentation(isPresented: $showTranslation, text: translateText)
        } else if let thumb = ImageCache.image(minithumbnail: item?.minithumbnail) {
            Image(nsImage: thumb).resizable().scaledToFit()
                .frame(maxWidth: box.width, maxHeight: box.height)
                .blur(radius: 12)
        }
    }

    /// 圖片上的右鍵選單
    @ViewBuilder
    private var imageMenu: some View {
        Group {
            if canSave {
                Button(action: save) { Label(L("另存為…"), systemImage: "square.and.arrow.down") }
            }
            Button(action: showInChat) { Label(L("顯示訊息"), systemImage: "arrow.right.circle") }
            if canSave {
                Button(action: copyMedia) { Label(L("拷貝媒體"), systemImage: "photo.on.rectangle") }
            }
            Button(action: translate) { Label(L("翻譯"), systemImage: "translate") }
                .disabled(fullPath == nil || working)
            if canSave {
                Button(action: copySubject) { Label(L("拷貝主題"), systemImage: "person.crop.rectangle") }
                    .disabled(fullPath == nil || working)
                Button(action: makeSticker) { Label(L("作為貼圖傳送"), systemImage: "face.smiling") }
                    .disabled(fullPath == nil || working)
            }
        }
        .labelStyle(.titleAndIcon)
    }

    // MARK: - 上下方資訊列與按鈕

    private var chrome: some View {
        VStack(spacing: 0) {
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
                toolbarButton("arrow.up.forward.app", L("用預覽程式開啟"), openExternally).disabled(bestAvailablePath == nil)
                toolbarButton("xmark", L("關閉"), close)
            }
            .padding(16)
            .background(LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom))

            Spacer()

            HStack {
                navButton("chevron.left", enabled: (index ?? 0) > 0) { step(-1) }
                Spacer()
                if let caption = item?.caption, !caption.isEmpty {
                    Text(caption)
                        .multilineTextAlignment(.center)
                        .lineLimit(4)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.5)))
                }
                Spacer()
                navButton("chevron.right", enabled: (index ?? 0) < photos.count - 1) { step(1) }
            }
            .padding(.horizontal, 20)

            // 功能列：縮小、放大、旋轉｜下載、轉傳
            HStack(spacing: 16) {
                Spacer()
                toolbarButton("minus.magnifyingglass", L("縮小")) { zoom(by: 1 / 1.5) }
                    .disabled(scale <= Self.zoomRange.lowerBound)
                toolbarButton("plus.magnifyingglass", L("放大")) { zoom(by: 1.5) }
                    .disabled(scale >= Self.zoomRange.upperBound)
                toolbarButton("rotate.left", L("旋轉"), rotate)
                Color.clear.frame(width: 24, height: 1)
                if canSave {
                    toolbarButton("arrow.down.to.line", L("儲存圖片…"), save)
                }
                if props?.canBeForwarded ?? false {
                    toolbarButton("arrowshape.turn.up.right", L("轉傳")) { showForward = true }
                        .popover(isPresented: $showForward, arrowEdge: .top) { forwardList }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
        }
        .foregroundStyle(.white)
    }

    private var forwardList: some View {
        ForwardChatList(
            onPick: { id in
                showForward = false
                guard let message else { return }
                close()
                telegram.startForward([message], to: id)
            },
            onBack: { showForward = false }
        )
        .foregroundStyle(Color.primary)
        .frame(width: 320, height: 420)
    }

    /// 貼圖會直接送進聊天，所以先預覽、按了「傳送貼圖」才送
    private func stickerConfirm(_ s: ImageTools.StickerFile) -> some View {
        ZStack {
            Color.black.opacity(0.75).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { sticker = nil }
            VStack(spacing: 24) {
                if let img = NSImage(contentsOf: s.url) {
                    Image(nsImage: img).resizable().scaledToFit().frame(maxWidth: 256, maxHeight: 256)
                }
                HStack(spacing: 12) {
                    Button(L("取消")) { sticker = nil }
                    Button(L("傳送貼圖")) { sendSticker(s) }.buttonStyle(.borderedProminent)
                }
                .controlSize(.large)
            }
        }
        // 底是黑的：淺色模式下按鈕文字也要用淺色
        .environment(\.colorScheme, .dark)
    }

    private func toolbarButton(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold)).frame(width: 30, height: 30)
                .contentShape(Rectangle())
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
                case 53:                    // Esc：先收掉貼圖預覽，再關檢視器
                    if sticker != nil { sticker = nil } else { close() }
                case 123: step(-1)          // ←
                case 124: step(1)           // →
                default: return false
                }
                return true
            }
            .frame(width: 0, height: 0)
        }
    }

    // MARK: - 縮放、旋轉

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { v in scale = min(max(baseScale * v.magnification, 1), Self.zoomRange.upperBound) }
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
            if scale != 1 { resetZoom() } else { scale = 2.5; baseScale = 2.5 }
        }
    }

    private func zoom(by factor: CGFloat) {
        withAnimation(.easeOut(duration: 0.2)) {
            var next = min(max(scale * factor, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
            if abs(next - 1) < 0.05 { next = 1 }
            // 拖曳過的位移跟著等比縮放；回到原大小以下就置中
            let ratio = next > 1 ? next / scale : 0
            offset = CGSize(width: offset.width * ratio, height: offset.height * ratio)
            baseOffset = offset
            scale = next
            baseScale = next
        }
    }

    private func rotate() {
        withAnimation(.easeOut(duration: 0.2)) {
            resetZoom()
            quarterTurns += 1
        }
    }

    private func resetZoom() {
        scale = 1; baseScale = 1; offset = .zero; baseOffset = .zero
    }

    // MARK: - 動作

    private func prepare() {
        item?.previews.first.map { telegram.download($0, priority: 32) }
        telegram.download(item?.file, priority: 32)
        // 預先下載左右兩張照片，切換時比較快（圖片檔可能很大，看到才下載）
        if let i = index {
            for j in [i - 1, i + 1] where photos.indices.contains(j) {
                if case .messagePhoto = photos[j].content {
                    telegram.download(ViewableImage(photos[j])?.file, priority: 8)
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
        guard canSave, let item else { return }
        Task { await telegram.saveAs(item.file, suggestedName: item.name) }
    }

    private func showInChat() {
        guard let id = currentId else { return }
        close()
        onShowInChat(id)
    }

    private func copyMedia() {
        guard let item else { return }
        Task { await telegram.copyMedia(item.file, isImage: true) }
    }

    /// 辨識圖片裡的文字，交給系統的翻譯視窗
    private func translate() {
        run { path in await ImageTools.recognizeText(path: path) } then: { text in
            guard let text else { telegram.showToast(L("圖片裡沒有文字")); return }
            translateText = text
            showTranslation = true
        }
    }

    private func copySubject() {
        run { path in await ImageTools.subject(path: path) } then: { image in
            guard let image else { telegram.showToast(L("找不到可以摳出的主題")); return }
            telegram.copyImage(image)
            telegram.showToast(L("已拷貝主題"))
        }
    }

    /// 有主體就用去背後的主體做貼圖，沒有就用整張圖
    private func makeSticker() {
        run { path -> ImageTools.StickerFile? in
            guard let image = await ImageTools.subject(path: path) ?? ImageTools.load(path: path) else { return nil }
            return await ImageTools.makeSticker(from: image)
        } then: { file in
            guard let file else { telegram.showToast(L("無法製作貼圖")); return }
            sticker = file
        }
    }

    private func sendSticker(_ s: ImageTools.StickerFile) {
        guard let chatId = message?.chatId else { return }
        close()
        Task { await telegram.sendSticker(s, to: chatId) }
    }

    /// 對原圖做一件需要時間的事；期間換了圖片或關掉檢視器就丟掉結果
    private func run<T>(_ work: @escaping (String) async -> T, then finish: @escaping (T) -> Void) {
        guard let path = fullPath, let id = currentId, !working else { return }
        working = true
        Task { @MainActor in
            let result = await work(path)
            working = false
            if currentId == id { finish(result) }
        }
    }
}
