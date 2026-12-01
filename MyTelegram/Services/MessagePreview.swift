import Foundation
import TDLibKit

/// 把 TDLib 的 MessageContent 轉成可顯示的文字（第一版只完整支援文字，其餘給標籤）
extension MessageContent {
    var previewText: String {
        switch self {
        case .messageText(let t): return URLDecoding.decodeURLs(in: t.text.text)
        case .messagePhoto(let p): return labeled(L("🖼 圖片"), p.caption.text)
        case .messageVideo(let v): return labeled(L("🎬 影片"), v.caption.text)
        case .messageAnimation(let a): return labeled("GIF", a.caption.text)
        case .messageDocument(let d): return labeled("📎 \(d.document.fileName)", d.caption.text)
        case .messageAudio(let a): return labeled("🎵 \(a.audio.title)", a.caption.text)
        case .messageVoiceNote: return L("🎤 語音訊息")
        case .messageVideoNote: return L("📹 影片訊息")
        case .messageSticker(let s): return L("%@ 貼圖", s.sticker.emoji)
        case .messageAnimatedEmoji(let e): return e.emoji
        case .messageDice(let d): return d.value > 0 ? "\(d.emoji) \(d.value)" : d.emoji
        case .messageLocation: return L("📍 位置")
        case .messageContact(let c): return "👤 \(c.contact.firstName) \(c.contact.lastName)"
        case .messagePoll(let p): return "📊 \(p.poll.question.text)"
        case .messageCall: return L("📞 通話")
        case .messageChatAddMembers: return L("加入了群組")
        case .messageChatJoinByLink: return L("透過連結加入群組")
        case .messageChatDeleteMember: return L("離開了群組")
        case .messagePinMessage: return L("置頂了一則訊息")
        default: return L("（不支援的訊息類型）")
        }
    }

    private func labeled(_ label: String, _ caption: String) -> String {
        caption.isEmpty ? label : "\(label) \(URLDecoding.decodeURLs(in: caption))"
    }
}

extension Message {
    var dateValue: Foundation.Date { Foundation.Date(timeIntervalSince1970: TimeInterval(date)) }
}
