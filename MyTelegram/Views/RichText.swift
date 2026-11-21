import AppKit
import Foundation
import SwiftUI
import TDLibKit

/// TDLib 的 FormattedText（文字＋entities）→ SwiftUI 可顯示的 AttributedString。
/// 連結、Email、電話可點；@提及用 mytg:// 自訂連結，由聊天室在 App 內打開；
/// 粗體、斜體、底線、刪除線、程式碼照原樣顯示。
enum RichText {
    /// App 內部連結：mytg://user/<username>、mytg://uid/<userId>
    static let scheme = "mytg"

    static func attributed(_ ft: FormattedText, outgoing: Bool) -> AttributedString {
        let text = ft.text
        var attr = AttributedString(text)
        let utf16 = text.utf16
        /// 網址的顯示文字要換成可讀版本（%E8%B3%87… → 資…）：先記下位置（字元數），最後從後往前換
        var urlRanges: [(start: Int, length: Int, decoded: String)] = []

        for e in ft.entities {
            // entities 的 offset／length 是 UTF-16 單位
            guard e.offset >= 0, e.length > 0, e.offset + e.length <= utf16.count else { continue }
            let lo = String.Index(utf16Offset: e.offset, in: text)
            let hi = String.Index(utf16Offset: e.offset + e.length, in: text)
            guard let range = Range(lo..<hi, in: attr) else { continue }
            let piece = String(text[lo..<hi])

            switch e.type {
            case .textEntityTypeBold:
                attr[range].inlinePresentationIntent = merge(attr[range].inlinePresentationIntent, .stronglyEmphasized)
            case .textEntityTypeItalic:
                attr[range].inlinePresentationIntent = merge(attr[range].inlinePresentationIntent, .emphasized)
            case .textEntityTypeUnderline:
                attr[range].underlineStyle = .single
            case .textEntityTypeStrikethrough:
                attr[range].strikethroughStyle = .single
            case .textEntityTypeCode, .textEntityTypePre, .textEntityTypePreCode:
                attr[range].inlinePresentationIntent = merge(attr[range].inlinePresentationIntent, .code)
            case .textEntityTypeUrl:
                // 連結本身用原始網址；畫面上顯示還原後的文字
                link(&attr, range, url(fromBare: piece), outgoing: outgoing)
                let decoded = URLDecoding.decodeURL(piece)
                if decoded != piece {
                    let start = attr.characters.distance(from: attr.startIndex, to: range.lowerBound)
                    let length = attr.characters.distance(from: range.lowerBound, to: range.upperBound)
                    urlRanges.append((start, length, decoded))
                }
            case .textEntityTypeTextUrl(let t):
                link(&attr, range, URL(string: t.url), outgoing: outgoing)
            case .textEntityTypeEmailAddress:
                link(&attr, range, URL(string: "mailto:\(piece)"), outgoing: outgoing)
            case .textEntityTypePhoneNumber:
                let digits = piece.filter { $0.isNumber || $0 == "+" }
                link(&attr, range, URL(string: "tel:\(digits)"), outgoing: outgoing)
            case .textEntityTypeMention:
                let name = piece.hasPrefix("@") ? String(piece.dropFirst()) : piece
                link(&attr, range, URL(string: "\(scheme)://user/\(name)"), outgoing: outgoing)
            case .textEntityTypeMentionName(let m):
                link(&attr, range, URL(string: "\(scheme)://uid/\(m.userId)"), outgoing: outgoing)
            case .textEntityTypeHashtag, .textEntityTypeCashtag, .textEntityTypeBotCommand:
                // 不開連結，只上色
                attr[range].foregroundColor = outgoing ? .white : NSColor(AccentTheme.current.color)
            default:
                break
            }
        }
        // 從後往前換：前面的字元位置不受影響；保留原本的連結、顏色、粗體等屬性
        for r in urlRanges.sorted(by: { $0.start > $1.start }) {
            let lo = attr.characters.index(attr.startIndex, offsetBy: r.start)
            let hi = attr.characters.index(lo, offsetBy: r.length)
            let attrs = attr[lo..<hi].runs.first?.attributes ?? AttributeContainer()
            attr.replaceSubrange(lo..<hi, with: AttributedString(r.decoded, attributes: attrs))
        }
        return attr
    }

    private static func merge(_ a: InlinePresentationIntent?, _ b: InlinePresentationIntent) -> InlinePresentationIntent {
        (a ?? []).union(b)
    }

    /// 自己的訊息是藍底：連結改白色加底線，否則會跟底色混在一起
    private static func link(_ attr: inout AttributedString, _ range: Range<AttributedString.Index>,
                             _ url: URL?, outgoing: Bool) {
        guard let url else { return }
        attr[range].link = url
        if outgoing {
            attr[range].foregroundColor = .white
            attr[range].underlineStyle = .single
        }
    }

    /// 「example.com/path」這種沒寫 https:// 的網址補上
    private static func url(fromBare s: String) -> URL? {
        let lower = s.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("tg://") {
            return URL(string: s)
        }
        return URL(string: "https://\(s)")
    }
}
