import Foundation
import TDLibKit

/// 表情面板：已安裝的貼圖組、最近用過的貼圖、收藏的 GIF，以及送出
extension TelegramService {
    func installedStickerSets() async -> [StickerSetInfo] {
        (try? await client.getInstalledStickerSets(stickerType: .stickerTypeRegular))?.sets ?? []
    }

    func stickers(inSet id: TdInt64) async -> [Sticker] {
        (try? await client.getStickerSet(setId: id))?.stickers ?? []
    }

    func recentStickers() async -> [Sticker] {
        (try? await client.getRecentStickers(isAttached: false))?.stickers ?? []
    }

    func savedGifs() async -> [Animation] {
        (try? await client.getSavedAnimations())?.animations ?? []
    }

    /// 送貼圖：直接用 TDLib 已知的檔案 id，不必重新上傳
    func sendSticker(_ s: Sticker, to chatId: Int64, replyTo: Int64?) async {
        let content = InputMessageContent.inputMessageSticker(InputMessageSticker(
            emoji: s.emoji,
            sticker: InputSticker(height: s.height, sticker: .inputFileId(InputFileId(id: s.sticker.id)),
                                  thumbnail: nil, width: s.width)
        ))
        await sendContent(content, to: chatId, replyTo: replyTo)
    }

    /// 圖片檢視器「作為貼圖傳送」：上傳剛做好的 WebP
    func sendSticker(_ f: ImageTools.StickerFile, to chatId: Int64) async {
        let content = InputMessageContent.inputMessageSticker(InputMessageSticker(
            emoji: "",
            sticker: InputSticker(height: f.height, sticker: .inputFileLocal(InputFileLocal(path: f.url.path)),
                                  thumbnail: nil, width: f.width)
        ))
        await sendContent(content, to: chatId, replyTo: nil)
    }

    func sendGif(_ a: Animation, to chatId: Int64, replyTo: Int64?) async {
        let content = InputMessageContent.inputMessageAnimation(InputMessageAnimation(
            animation: InputAnimation(addedStickerFileIds: [], animation: .inputFileId(InputFileId(id: a.animation.id)),
                                      duration: a.duration, height: a.height, thumbnail: nil, width: a.width),
            caption: nil, hasSpoiler: false, showCaptionAboveMedia: false
        ))
        await sendContent(content, to: chatId, replyTo: replyTo)
    }

    private func sendContent(_ content: InputMessageContent, to chatId: Int64, replyTo: Int64?) async {
        let reply = replyTo.map {
            InputMessageReplyTo.inputMessageReplyToMessage(
                InputMessageReplyToMessage(checklistTaskId: 0, messageId: $0, pollOptionId: "", quote: nil)
            )
        }
        do {
            let sent = try await client.sendMessage(
                chatId: chatId, inputMessageContent: content, options: nil,
                replyMarkup: nil, replyTo: reply, topicId: nil
            )
            if messages[chatId] != nil, !(messages[chatId]!.contains { $0.id == sent.id }) {
                messages[chatId]!.append(sent)
            }
        } catch { report(error) }
    }
}
