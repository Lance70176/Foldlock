import Combine
import SwiftUI
import TDLibKit

/// 聊天標題列按鈕要 ChatView 做的事（資訊、搜尋、加密金鑰）
enum ChatToolbarCommand {
    case info
    case toggleSearch
    case openSearch
    case showKey
}

/// 標題列 → ChatView 的傳話筒。每個視窗一個，主視窗與獨立聊天視窗互不干擾。
final class ChatToolbarBridge: ObservableObject {
    let commands = PassthroughSubject<(chatId: Int64, command: ChatToolbarCommand), Never>()

    func send(_ command: ChatToolbarCommand, to chatId: Int64) {
        commands.send((chatId, command))
    }
}

/// 聊天標題列（頭像＋名稱＋狀態、秘密聊天選項、搜尋、更多）。
///
/// 主視窗把它掛在 `ChatView(...).id(chatId)` 外面：切換聊天時 ChatView 整個重建，
/// 但 NSToolbar 的項目會沿用、只更新內容。掛在裡面的話每次切換都要重建整組工具列
/// （實測每次約 100ms，是切換聊天最大的一塊）。
struct ChatToolbar: ViewModifier {
    @EnvironmentObject private var telegram: TelegramService
    let chat: ChatItem
    let bridge: ChatToolbarBridge

    private var isSaved: Bool { telegram.isSavedMessages(chat.id) }
    private var isSecretChat: Bool { if case .chatTypeSecret? = chat.type { return true } else { return false } }
    private var secret: SecretChat? { telegram.secretChat(of: chat.id) }
    private var secretBlocked: Bool {
        guard isSecretChat else { return false }
        if case .secretChatStateReady? = secret?.state { return false }
        return true
    }
    /// 「查看資訊」可不可以按：私聊（不含儲存的訊息）、秘密聊天、群組／頻道
    private var hasInfo: Bool {
        if case .chatTypePrivate? = chat.type { return !isSaved }
        if isSecretChat { return true }
        return telegram.isGroupOrChannel(chat)
    }

    private func send(_ c: ChatToolbarCommand) { bridge.send(c, to: chat.id) }

    func body(content: Content) -> some View {
        content
            // 視窗標題仍設定（視窗選單、Mission Control 會用到），畫面上改用自訂標題列（H1）
            .navigationTitle(isSaved ? L("儲存的訊息") : chat.title)
            .toolbar(removing: .title)
            .toolbar {
                // H1／H2：頭像＋名稱＋「8 位成員，2 人在線上」；點一下開聊天資訊（H3）
                ToolbarItem(placement: .navigation) {
                    Button { send(.info) } label: {
                        HStack(spacing: 10) {
                            if isSaved {
                                SavedMessagesAvatar(size: 30)
                            } else {
                                Avatar(title: chat.title, id: chat.id, photo: chat.photo?.small,
                                       minithumbnail: chat.photo?.minithumbnail, size: 30)
                            }
                            VStack(alignment: .leading, spacing: 0) {
                                Text(isSaved ? L("儲存的訊息") : chat.title)
                                    .font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                                    .foregroundStyle(isSecretChat ? AnyShapeStyle(Color.green) : AnyShapeStyle(.primary))
                                let sub = telegram.subtitle(chatId: chat.id)
                                if !sub.isEmpty {
                                    Text(sub).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("查看資訊"))
                }
                if isSecretChat {
                    // D4：自毀計時、加密金鑰
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Picker(L("自毀計時"), selection: Binding(
                                get: { chat.autoDeleteTime },
                                set: { v in Task { await telegram.setSelfDestruct(chat.id, seconds: v) } }
                            )) {
                                ForEach(TelegramService.selfDestructOptions, id: \.self) {
                                    Text(TelegramService.selfDestructLabel($0)).tag($0)
                                }
                            }
                            .pickerStyle(.inline)
                        } label: {
                            Label(chat.autoDeleteTime > 0 ? TelegramService.selfDestructLabel(chat.autoDeleteTime) : L("自毀計時"),
                                  systemImage: chat.autoDeleteTime > 0 ? "timer.circle.fill" : "timer")
                        }
                        .help(L("自毀計時：對方讀了訊息之後，經過設定的時間自動刪除（雙方都刪）"))
                        .disabled(secretBlocked)
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button { send(.showKey) } label: { Image(systemName: "key") }
                            .help(L("加密金鑰"))
                            .disabled(secret == nil || secret?.keyHash.isEmpty == true)
                    }
                }
                // H3：搜尋＋更多（取代原本的 ⓘ；資訊改成點標題列或「更多」裡的「查看資訊」）
                ToolbarItem(placement: .primaryAction) {
                    Button { send(.toggleSearch) } label: { Image(systemName: "magnifyingglass") }
                        .help(L("在此聊天中搜尋") + "（⌘F）")
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button(L("查看資訊"), systemImage: "info.circle") { send(.info) }
                            .disabled(!hasInfo)
                        Button(L("在此聊天中搜尋"), systemImage: "magnifyingglass") { send(.openSearch) }
                        Divider()
                        if telegram.isMuted(chat) {
                            Button(L("開啟通知"), systemImage: "bell") { Task { await telegram.setMute(chat.id, seconds: 0) } }
                        } else {
                            Button(L("關閉通知"), systemImage: "bell.slash") {
                                Task { await telegram.setMute(chat.id, seconds: Int(Int32.max)) }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .menuIndicator(.hidden)
                    .help(L("更多"))
                }
            }
    }
}
