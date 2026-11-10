import AppKit
import SwiftUI
import TDLibKit

struct ChatView: View {
    @EnvironmentObject private var telegram: TelegramService
    @EnvironmentObject private var lock: AppLockManager
    let chat: ChatItem
    @State private var draft = ""
    /// 正在回覆的訊息（輸入框上方顯示預覽）
    @State private var replyingTo: Message?
    /// 圖片檢視器正在看哪一則（nil = 沒開）
    @State private var viewingPhoto: Int64?
    /// 設定 → 一般 → 訊息文字大小（⌘＋ ⌘－ ⌘0 也能調）
    @AppStorage(ChatFontSize.key) private var fontSize = ChatFontSize.default

    /// 這個聊天裡的圖片訊息，給檢視器左右切換用
    private var photoMessages: [Message] {
        items.filter { if case .messagePhoto = $0.content { return true } else { return false } }
    }
    @FocusState private var composerFocused: Bool

    private var items: [Message] { telegram.messages[chat.id] ?? [] }

    /// 發送者顯示名稱：自己發的顯示「你」
    private func displayName(of m: Message) -> String {
        m.isOutgoing ? L("你") : telegram.senderAvatar(of: m).title
    }

    /// 這則訊息若是「回覆」，回傳被回覆訊息的摘要（泡泡上方的引用條）
    private func replyInfo(for m: Message) -> ReplyInfo? {
        guard case .messageReplyToMessage(let r)? = m.replyTo else { return nil }
        let chatId = r.chatId == 0 ? chat.id : r.chatId
        let target = telegram.replyTarget(chatId: chatId, messageId: r.messageId)
        let quote = r.quote?.text.text ?? ""
        let text = !quote.isEmpty ? quote
            : target?.content.previewText ?? r.content?.previewText ?? "…"
        return ReplyInfo(messageId: r.messageId, name: target.map(displayName) ?? "…", text: text)
    }

    private func isLastOfRun(_ i: Int) -> Bool {
        guard i + 1 < items.count else { return true }
        let m = items[i], next = items[i + 1]
        return next.isOutgoing != m.isOutgoing || telegram.senderKey(of: next) != telegram.senderKey(of: m)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, m in
                            Bubble(
                                message: m,
                                sender: chat.id > 0 ? nil : telegram.senderName(of: m),
                                status: telegram.outgoingStatus(of: m),
                                // 同一人連續發的訊息，只在最後一則旁邊顯示頭像（跟官方 App 一樣）
                                avatar: !m.isOutgoing && isLastOfRun(i) ? telegram.senderAvatar(of: m) : nil,
                                reply: replyInfo(for: m),
                                onReply: {
                                    replyingTo = m
                                    composerFocused = true
                                },
                                onJumpToReply: { id in
                                    withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
                                },
                                onOpenPhoto: { viewingPhoto = m.id }
                            )
                            .id(m.id)
                        }
                    }
                    .padding(12)
                }
                .onAppear { scrollToBottom(proxy, animated: false) }
                .onChange(of: items.last?.id) { _, _ in
                    scrollToBottom(proxy, animated: true)
                    Task { await telegram.markRead(chatId: chat.id) }
                }
            }

            Divider()

            if let r = replyingTo {
                HStack(spacing: 10) {
                    Image(systemName: "arrowshape.turn.up.left.fill").foregroundStyle(.tint)
                    RoundedRectangle(cornerRadius: 1.5).fill(.tint).frame(width: 3)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("回覆 %@", displayName(of: r))).font(.caption.bold()).foregroundStyle(.tint)
                        Text(r.content.previewText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Button {
                        replyingTo = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    // 圖片檢視器開著時，Esc 留給檢視器關閉用
                    .keyboardShortcut(viewingPhoto == nil ? KeyboardShortcut(.escape, modifiers: []) : nil)
                    .help(L("取消回覆"))
                }
                .frame(height: 34)
                .padding(.horizontal, 12).padding(.top, 8)
            }

            HStack(spacing: 8) {
                TextField(L("輸入訊息…"), text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: fontSize))
                    .lineLimit(1...6)
                    .focused($composerFocused)
                    .onSubmit(send)
                Button(action: send) {
                    Image(systemName: "paperplane.fill")
                }
                .buttonStyle(.borderless)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(12)
        }
        .overlay {
            if viewingPhoto != nil {
                PhotoViewer(photos: photoMessages, currentId: $viewingPhoto)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: viewingPhoto != nil)
        .navigationTitle(telegram.isSavedMessages(chat.id) ? L("儲存的訊息") : chat.title)
        .task { await telegram.open(chatId: chat.id) }
        .onDisappear { Task { await telegram.close(chatId: chat.id) } }
    }

    private func send() {
        let text = draft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let replyId = replyingTo?.id
        draft = ""
        replyingTo = nil
        lock.noteActivity() // 有傳出訊息 → 自動上鎖重新計時
        Task { await telegram.send(text: text, to: chat.id, replyTo: replyId) }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let last = items.last?.id else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last, anchor: .bottom) }
        } else {
            proxy.scrollTo(last, anchor: .bottom)
        }
    }
}

private struct Bubble: View {
    let message: Message
    /// 群組裡顯示發送者名稱；私聊為 nil
    let sender: String?
    /// 自己發出的訊息才有（✓ / ✓✓ / 傳送中 / 失敗）
    let status: OutgoingStatus?
    /// 對方訊息、且是同一人連續訊息的最後一則時才有
    let avatar: (id: Int64, title: String, photo: File?)?
    /// 這則是回覆時，被回覆訊息的摘要
    let reply: ReplyInfo?
    let onReply: () -> Void
    let onJumpToReply: (Int64) -> Void
    let onOpenPhoto: () -> Void

    @AppStorage(ChatFontSize.key) private var fontSize = ChatFontSize.default

    private var outgoing: Bool { message.isOutgoing }
    private static let avatarSize: CGFloat = 30

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if outgoing {
                Spacer(minLength: 80)
            } else if let avatar {
                Avatar(title: avatar.title, id: avatar.id, photo: avatar.photo, size: Self.avatarSize)
            } else {
                // 沒頭像的訊息也保留位置，讓同一人的泡泡左緣對齊
                Color.clear.frame(width: Self.avatarSize, height: 1)
            }
            bubble
                .contentShape(Rectangle())
                // 右鍵選單（取代原本的系統文字選單）
                .contextMenu {
                    Button {
                        onReply()
                    } label: {
                        Label(L("回覆"), systemImage: "arrowshape.turn.up.left")
                    }
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(copyText, forType: .string)
                    } label: {
                        Label(L("複製文字"), systemImage: "doc.on.doc")
                    }
                    .disabled(copyText.isEmpty)
                }
            if !outgoing { Spacer(minLength: 80) }
        }
    }

    /// 可複製的文字：一般訊息的內容或圖片／影片的說明
    private var copyText: String {
        switch message.content {
        case .messageText(let t): return t.text.text
        case .messagePhoto(let p): return p.caption.text
        case .messageVideo(let v): return v.caption.text
        case .messageAnimation(let a): return a.caption.text
        case .messageDocument(let d): return d.caption.text
        default: return ""
        }
    }

    /// 泡泡頂端的引用條：左邊一條色線＋被回覆者名稱＋一行預覽，點一下跳到原訊息
    @ViewBuilder
    private var replyHeader: some View {
        if let reply {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(outgoing ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(reply.name).font(.caption.bold())
                        .foregroundStyle(outgoing ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
                    Text(reply.text).font(.caption).lineLimit(1)
                        .foregroundStyle(outgoing ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
                }
            }
            .padding(.vertical, 4).padding(.horizontal, 6)
            .frame(maxWidth: 300, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(outgoing ? AnyShapeStyle(.white.opacity(0.18)) : AnyShapeStyle(.tint.opacity(0.1)))
            )
            .contentShape(Rectangle())
            .onTapGesture { onJumpToReply(reply.messageId) }
            .help(L("跳到原訊息"))
        }
    }

    @ViewBuilder
    private var bubble: some View {
        switch message.content {
        case .messagePhoto(let p):
            mediaBubble(caption: p.caption.text) { PhotoView(photo: p.photo, onOpen: onOpenPhoto) }
        case .messageVideo(let v):
            mediaBubble(caption: v.caption.text) {
                VideoThumbView(kind: .video(duration: v.video.duration),
                               thumbnail: v.video.thumbnail, minithumbnail: v.video.minithumbnail,
                               file: v.video.video, width: v.video.width, height: v.video.height)
            }
        case .messageAnimation(let a):
            mediaBubble(caption: a.caption.text) {
                VideoThumbView(kind: .gif,
                               thumbnail: a.animation.thumbnail, minithumbnail: a.animation.minithumbnail,
                               file: a.animation.animation, width: a.animation.width, height: a.animation.height)
            }
        case .messageVideoNote(let n):
            // 圓形影片：跟貼圖一樣不加泡泡底色
            VStack(alignment: outgoing ? .trailing : .leading, spacing: 4) {
                VideoThumbView(kind: .round(duration: n.videoNote.duration),
                               thumbnail: n.videoNote.thumbnail, minithumbnail: n.videoNote.minithumbnail,
                               file: n.videoNote.video, width: n.videoNote.length, height: n.videoNote.length)
                floatingMeta
            }
        case .messageSticker(let s):
            // 貼圖：官方 App 也不加泡泡底色
            VStack(alignment: outgoing ? .trailing : .leading, spacing: 4) {
                senderLabel
                StickerView(sticker: s.sticker)
                floatingMeta
            }
        default:
            textBubble
        }
    }

    /// 圖片／影片／GIF：媒體在上、說明文字＋時間在下，泡泡內距較小
    private func mediaBubble<Media: View>(caption: String, @ViewBuilder media: () -> Media) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            senderLabel.padding(.horizontal, 6).padding(.top, 2)
            replyHeader
            media()
            BubbleContentLayout(maxWidth: 320) {
                if !caption.isEmpty {
                    Text(caption)
                        .font(.system(size: fontSize))
                        .multilineTextAlignment(.leading)
                }
                meta
            }
            .padding(.horizontal, 6).padding(.bottom, 2)
        }
        .padding(4)
        .modifier(BubbleBackground(outgoing: outgoing))
    }

    /// 沒有泡泡的訊息（貼圖、圓形影片）用的時間＋打勾：放在半透明小膠囊裡
    private var floatingMeta: some View {
        HStack(spacing: 4) {
            Text(message.dateValue, format: .dateTime.hour().minute()).font(.caption2)
            if let status { StatusTicks(status: status, color: .white) }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(Capsule().fill(.black.opacity(0.35)))
    }

    private var textBubble: some View {
        VStack(alignment: .leading, spacing: 3) {
            senderLabel
            replyHeader
            // 泡泡寬度貼合內容：文字與「時間＋打勾」取較寬者，不再撐滿整行
            BubbleContentLayout(maxWidth: 540) {
                Text(message.content.previewText)
                    .font(.system(size: fontSize))
                    .multilineTextAlignment(.leading)
                meta
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .modifier(BubbleBackground(outgoing: outgoing))
    }

    @ViewBuilder
    private var senderLabel: some View {
        if !outgoing, let sender {
            Text(sender).font(.caption.bold()).foregroundStyle(.tint)
        }
    }

    private var meta: some View {
        HStack(spacing: 4) {
            Text(message.dateValue, format: .dateTime.hour().minute())
                .font(.caption2)
            if let status {
                StatusTicks(status: status, color: .white.opacity(0.9))
            }
        }
        .foregroundStyle(outgoing ? .white.opacity(0.75) : .secondary)
    }
}

/// 被回覆訊息的摘要
struct ReplyInfo {
    let messageId: Int64
    let name: String
    let text: String
}

private struct BubbleBackground: ViewModifier {
    let outgoing: Bool

    func body(content: Content) -> some View {
        content
            .foregroundStyle(outgoing ? .white : .primary)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(outgoing ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
            )
    }
}

/// 泡泡內容排版：第 1 個子 view 是訊息文字（靠左、可換行），第 2 個是時間＋打勾（靠右下）。
/// 寬度 = max(文字寬, 時間寬)，上限 maxWidth；這樣短訊息的泡泡會貼合內容。
struct BubbleContentLayout: Layout {
    var maxWidth: CGFloat
    var spacing: CGFloat = 2

    private func limit(_ proposal: ProposedViewSize) -> CGFloat {
        min(proposal.width ?? maxWidth, maxWidth)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // 只有 1 個子 view = 沒有文字（例如沒說明的圖片），只排時間＋打勾
        if subviews.count == 1 {
            let meta = subviews[0].sizeThatFits(.unspecified)
            return CGSize(width: min(meta.width, limit(proposal)), height: meta.height)
        }
        guard subviews.count == 2 else { return .zero }
        let width = limit(proposal)
        let text = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        let meta = subviews[1].sizeThatFits(.unspecified)
        let w = min(max(text.width, meta.width), width)
        return CGSize(width: w, height: text.height + spacing + meta.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        if subviews.count == 1 {
            subviews[0].place(at: CGPoint(x: bounds.maxX, y: bounds.minY), anchor: .topTrailing,
                              proposal: .unspecified)
            return
        }
        guard subviews.count == 2 else { return }
        let text = subviews[0].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: bounds.width, height: text.height))
        subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.minY + text.height + spacing),
                          anchor: .topTrailing, proposal: .unspecified)
    }
}
