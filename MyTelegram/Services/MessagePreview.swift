import Foundation
import TDLibKit

/// 把 TDLib 的 MessageContent 轉成可顯示的文字（第一版只完整支援文字，其餘給標籤）
extension MessageContent {
    var previewText: String {
        switch self {
        case .messageText(let t): return t.text.text
        case .messagePhoto(let p): return labeled("🖼 圖片", p.caption.text)
        case .messageVideo(let v): return labeled("🎬 影片", v.caption.text)
        case .messageAnimation(let a): return labeled("GIF", a.caption.text)
        case .messageDocument(let d): return labeled("📎 \(d.document.fileName)", d.caption.text)
        case .messageAudio(let a): return labeled("🎵 \(a.audio.title)", a.caption.text)
        case .messageVoiceNote: return "🎤 語音訊息"
        case .messageVideoNote: return "📹 影片訊息"
        case .messageSticker(let s): return "\(s.sticker.emoji) 貼圖"
        case .messageLocation: return "📍 位置"
        case .messageContact(let c): return "👤 \(c.contact.firstName) \(c.contact.lastName)"
        case .messagePoll(let p): return "📊 \(p.poll.question.text)"
        case .messageCall: return "📞 通話"
        case .messageChatAddMembers: return "加入了群組"
        case .messageChatJoinByLink: return "透過連結加入群組"
        case .messageChatDeleteMember: return "離開了群組"
        case .messagePinMessage: return "置頂了一則訊息"
        default: return "（不支援的訊息類型）"
        }
    }

    private func labeled(_ label: String, _ caption: String) -> String {
        caption.isEmpty ? label : "\(label) \(caption)"
    }
}

extension Message {
    var dateValue: Foundation.Date { Foundation.Date(timeIntervalSince1970: TimeInterval(date)) }
}
