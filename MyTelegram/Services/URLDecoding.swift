import Foundation

/// 貼上網址時把 %E8%B3%87… 這種編碼還原成中文等可讀文字（跟瀏覽器網址列顯示的一樣）。
/// 只動網址裡「非 ASCII」的編碼；%20、%2F、%3F、%26 這類 ASCII 跳脫碼保留，避免改變網址意思。
enum URLDecoding {
    private static let urlPattern = try! NSRegularExpression(pattern: #"(?i)\b(?:https?://|www\.)[^\s<>"]+"#)
    private static let runPattern = try! NSRegularExpression(pattern: #"(?:%[0-9A-Fa-f]{2})+"#)

    /// 文字裡每個網址都做還原；沒有可還原的就原樣回傳
    static func decodeURLs(in text: String) -> String {
        guard text.contains("%") else { return text }
        let ns = text as NSString
        var out = text
        // 從後面往前換，前面的範圍才不會跑掉
        for m in urlPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let url = ns.substring(with: m.range)
            let decoded = decodeURL(url)
            if decoded != url, let r = Range(m.range, in: out) {
                out.replaceSubrange(r, with: decoded)
            }
        }
        return out
    }

    static func decodeURL(_ url: String) -> String {
        let ns = url as NSString
        var out = ""
        var last = 0
        for m in runPattern.matches(in: url, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += decodeRun(ns.substring(with: m.range))
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    /// 一段連續的 %XX：ASCII 位元組保留原編碼；連續的非 ASCII 位元組若是合法 UTF-8 且可見就換成文字
    private static func decodeRun(_ run: String) -> String {
        let hexes = run.split(separator: "%").map(String.init)
        let bytes = hexes.compactMap { UInt8($0, radix: 16) }
        guard bytes.count == hexes.count else { return run }

        var out = ""
        var i = 0
        while i < bytes.count {
            if bytes[i] < 0x80 {
                out += "%" + hexes[i]
                i += 1
                continue
            }
            var j = i
            while j < bytes.count, bytes[j] >= 0x80 { j += 1 }
            let chunk = Array(bytes[i..<j])
            if let s = String(bytes: chunk, encoding: .utf8), isSafe(s) {
                out += s
            } else {
                out += hexes[i..<j].map { "%" + $0 }.joined()
            }
            i = j
        }
        return out
    }

    /// 空白、控制字元、看不見的格式字元（零寬、方向控制）還原後會讓網址斷掉或被偽裝，維持編碼
    private static func isSafe(_ s: String) -> Bool {
        !s.unicodeScalars.contains { sc in
            CharacterSet.whitespacesAndNewlines.contains(sc)
                || CharacterSet.controlCharacters.contains(sc)
                || sc.properties.generalCategory == .format
        }
    }
}
