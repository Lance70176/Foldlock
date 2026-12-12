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

// MARK: - 引用區塊（blockquote／可收合引用）

extension RichText {
    /// 訊息文字切出來的一段：一般文字，或一塊引用
    enum Segment {
        case text(AttributedString)
        case quote(AttributedString, expandable: Bool)
    }

    /// 文字裡有引用（blockquote）時，依引用切成數段；沒有引用回傳 nil（照原本整段顯示）。
    static func segments(_ ft: FormattedText, outgoing: Bool) -> [Segment]? {
        let total = ft.text.utf16.count
        var quotes: [(lo: Int, hi: Int, expandable: Bool)] = []
        for e in ft.entities {
            let expandable: Bool
            switch e.type {
            case .textEntityTypeBlockQuote: expandable = false
            case .textEntityTypeExpandableBlockQuote: expandable = true
            default: continue
            }
            guard e.offset >= 0, e.length > 0, e.offset + e.length <= total else { continue }
            quotes.append((e.offset, e.offset + e.length, expandable))
        }
        guard !quotes.isEmpty else { return nil }
        quotes.sort { $0.lo < $1.lo }

        let units = Array(ft.text.utf16)
        var out: [Segment] = []
        var cursor = 0
        for q in quotes where q.lo >= cursor {   // 重疊的引用略過（正常不會出現）
            if let s = slice(ft, units, cursor, q.lo, outgoing: outgoing) { out.append(.text(s)) }
            if let s = slice(ft, units, q.lo, q.hi, outgoing: outgoing) { out.append(.quote(s, expandable: q.expandable)) }
            cursor = q.hi
        }
        if let s = slice(ft, units, cursor, total, outgoing: outgoing) { out.append(.text(s)) }
        return out
    }

    /// 取出 UTF-16 範圍 [lo, hi) 的文字（去掉頭尾的換行／空白），連同落在範圍內的格式一起轉成 AttributedString
    private static func slice(_ ft: FormattedText, _ units: [UInt16], _ lo: Int, _ hi: Int,
                              outgoing: Bool) -> AttributedString? {
        var lo = lo, hi = hi
        let blank: (UInt16) -> Bool = { $0 == 0x0A || $0 == 0x0D || $0 == 0x20 || $0 == 0x09 }
        while lo < hi, blank(units[lo]) { lo += 1 }
        while hi > lo, blank(units[hi - 1]) { hi -= 1 }
        guard lo < hi else { return nil }

        let entities: [TextEntity] = ft.entities.compactMap { e in
            switch e.type {
            case .textEntityTypeBlockQuote, .textEntityTypeExpandableBlockQuote: return nil
            default: break
            }
            let a = max(e.offset, lo), b = min(e.offset + e.length, hi)
            guard a < b else { return nil }
            return TextEntity(length: b - a, offset: a - lo, type: e.type)
        }
        let text = String(decoding: units[lo..<hi], as: UTF16.self)
        return attributed(FormattedText(entities: entities, text: text), outgoing: outgoing)
    }
}

/// 訊息內文：一般情況就是一段 Text；有引用時，引用另外畫成區塊（可收合的預設收起）。
struct RichTextView: View {
    let text: FormattedText
    let outgoing: Bool
    let fontSize: CGFloat

    var body: some View {
        if let segments = RichText.segments(text, outgoing: outgoing) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                    switch seg {
                    case .text(let s):
                        plain(s)
                    case .quote(let s, let expandable):
                        QuoteBlock(text: s, expandable: expandable, outgoing: outgoing, fontSize: fontSize)
                    }
                }
            }
        } else {
            plain(RichText.attributed(text, outgoing: outgoing))
        }
    }

    private func plain(_ s: AttributedString) -> some View {
        Text(s)
            .font(.system(size: fontSize))
            .lineSpacing(3)
            .textSelection(.enabled)
            .multilineTextAlignment(.leading)
    }
}

/// 引用區塊：左側色條＋淡底色。可收合的引用超過 3 行時只顯示 3 行，點一下展開，再點箭頭收起。
struct QuoteBlock: View {
    let text: AttributedString
    let expandable: Bool
    let outgoing: Bool
    let fontSize: CGFloat

    private static let collapsedLines = 3
    @State private var expanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var shownHeight: CGFloat = 0

    /// 內容真的超過收合行數才有收合／展開
    private var collapsible: Bool { expandable && (expanded || fullHeight > shownHeight + 1) }
    private var collapsed: Bool { expandable && !expanded }
    private var tint: Color { outgoing ? .white : AccentTheme.current.color }

    var body: some View {
        styled(Text(text))
            .lineLimit(collapsed ? Self.collapsedLines : nil)
            .textSelection(.enabled)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shownHeight = $0 }
            // 量完整高度：跟收起時的高度比，才知道是不是真的被截斷
            .background(alignment: .topLeading) {
                if collapsed {
                    styled(Text(text))
                        .fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                }
            }
            .padding(.leading, 9).padding(.trailing, 20).padding(.vertical, 5)
            .overlay(alignment: .topTrailing) {
                Image(systemName: "quote.closing")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(tint.opacity(0.8))
                    .padding(5)
            }
            .overlay(alignment: .bottomTrailing) {
                if collapsible {
                    Button { toggle() } label: {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(tint)
                            .padding(5)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(expanded ? L("收合") : L("展開"))
                }
            }
            .background(tint.opacity(outgoing ? 0.16 : 0.1))
            .overlay(alignment: .leading) { Rectangle().fill(tint).frame(width: 3) }
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .contentShape(Rectangle())
            // 收起時整塊都可以點開；展開後只靠箭頭收起，才不會妨礙選取文字、點連結
            .onTapGesture { if collapsible && !expanded { toggle() } }
    }

    private func styled(_ t: SwiftUI.Text) -> some View {
        t.font(.system(size: fontSize - 1))
            .lineSpacing(3)
            .multilineTextAlignment(.leading)
    }

    private func toggle() {
        withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
    }
}
