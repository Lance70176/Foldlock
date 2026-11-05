import SwiftUI
import TDLibKit

struct ChatView: View {
    @EnvironmentObject private var telegram: TelegramService
    @EnvironmentObject private var lock: AppLockManager
    let chat: ChatItem
    @State private var draft = ""

    private var items: [Message] { telegram.messages[chat.id] ?? [] }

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
                                avatar: !m.isOutgoing && isLastOfRun(i) ? telegram.senderAvatar(of: m) : nil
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

            HStack(spacing: 8) {
                TextField("輸入訊息…", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...6)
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
        .navigationTitle(chat.title)
        .task { await telegram.open(chatId: chat.id) }
        .onDisappear { Task { await telegram.close(chatId: chat.id) } }
    }

    private func send() {
        let text = draft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        draft = ""
        lock.noteActivity() // 有傳出訊息 → 自動上鎖重新計時
        Task { await telegram.send(text: text, to: chat.id) }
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
            if !outgoing { Spacer(minLength: 80) }
        }
    }

    @ViewBuilder
    private var bubble: some View {
        if case .messagePhoto(let p) = message.content {
            // 圖片訊息：圖片在上、說明文字＋時間在下，泡泡內距較小
            VStack(alignment: .leading, spacing: 4) {
                senderLabel.padding(.horizontal, 6).padding(.top, 2)
                PhotoView(photo: p.photo)
                BubbleContentLayout(maxWidth: 320) {
                    if !p.caption.text.isEmpty {
                        Text(p.caption.text)
                            .multilineTextAlignment(.leading)
                            .textSelection(.enabled)
                    }
                    meta
                }
                .padding(.horizontal, 6).padding(.bottom, 2)
            }
            .padding(4)
            .modifier(BubbleBackground(outgoing: outgoing))
        } else {
            VStack(alignment: .leading, spacing: 2) {
                senderLabel
                // 泡泡寬度貼合內容：文字與「時間＋打勾」取較寬者，不再撐滿整行
                BubbleContentLayout(maxWidth: 540) {
                    Text(message.content.previewText)
                        .multilineTextAlignment(.leading)
                        .textSelection(.enabled)
                    meta
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .modifier(BubbleBackground(outgoing: outgoing))
        }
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
