import SwiftUI
import TDLibKit

struct ChatView: View {
    @EnvironmentObject private var telegram: TelegramService
    @EnvironmentObject private var lock: AppLockManager
    let chat: ChatItem
    @State private var draft = ""

    private var items: [Message] { telegram.messages[chat.id] ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(items, id: \.id) { m in
                            Bubble(message: m, sender: chat.id > 0 ? nil : telegram.senderName(of: m))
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

    var body: some View {
        HStack {
            if message.isOutgoing { Spacer(minLength: 60) }
            VStack(alignment: .leading, spacing: 2) {
                if !message.isOutgoing, let sender {
                    Text(sender).font(.caption.bold()).foregroundStyle(.tint)
                }
                Text(message.content.previewText)
                    .textSelection(.enabled)
                Text(message.dateValue, format: .dateTime.hour().minute())
                    .font(.caption2)
                    .foregroundStyle(message.isOutgoing ? .white.opacity(0.7) : .secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .foregroundStyle(message.isOutgoing ? .white : .primary)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(message.isOutgoing ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
            )
            .fixedSize(horizontal: false, vertical: true)
            if !message.isOutgoing { Spacer(minLength: 60) }
        }
    }
}
