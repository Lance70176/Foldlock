import AppKit
import SwiftUI

/// Telegram 的 7 種對話對象顏色（accentColorId 0–6：紅、橘、紫、綠、青、藍、粉）。
/// 名稱、預設頭像、引用條都用同一個顏色，跟官方 App 一致（M3、L6、M5）。
enum PeerColor {
    private static func c(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// 預設頭像漸層（上 → 下）
    private static let avatarTop: [UInt32] = [0xFF845E, 0xFEBB5B, 0xB694F9, 0x9AD164, 0x5BCBE3, 0x5CAFFA, 0xFF8AAC]
    private static let avatarBottom: [UInt32] = [0xD45246, 0xF68136, 0x6C61DF, 0x46BA43, 0x359AD4, 0x408ACF, 0xD95574]
    /// 名稱文字顏色（淺色／深色模式）
    private static let nameLight: [UInt32] = [0xCC5049, 0xD67722, 0x955CDB, 0x40A920, 0x309EBA, 0x368AD1, 0xC7508B]
    private static let nameDark: [UInt32] = [0xFF7A70, 0xFFA357, 0xB18FFF, 0x6FD45A, 0x4CC3E0, 0x5FAEFF, 0xFF7DB6]

    /// accentColorId ≥ 7 是 Premium 自訂色，這裡退回用 id 推算
    static func index(accent: Int?, id: Int64) -> Int {
        if let a = accent, (0..<7).contains(a) { return a }
        return Int(UInt64(bitPattern: id) % 7)
    }

    static func avatarGradient(_ i: Int) -> LinearGradient {
        LinearGradient(colors: [c(avatarTop[i % 7]), c(avatarBottom[i % 7])], startPoint: .top, endPoint: .bottom)
    }

    static func name(_ i: Int, dark: Bool) -> Color {
        c((dark ? nameDark : nameLight)[i % 7])
    }

    /// 頭像首字母（L6）：去掉開頭的括號與符號；拉丁字母取前兩個單字的首字母並轉大寫（Louis DB → LD）
    static func initials(_ title: String) -> String {
        let trimmed = title.unicodeScalars.drop { !CharacterSet.letters.union(.decimalDigits).contains($0) }
        let s = String(String.UnicodeScalarView(trimmed))
        guard let first = s.first else { return String(title.first ?? "?") }
        if first.isASCII && first.isLetter {
            // 只看前兩個字（空格分隔）；第二個字是英文字母開頭才取（riskgm 风控 → R；Louis DB → LD）
            let words = s.split(separator: " ").prefix(2)
            var letters = String(first)
            if words.count > 1, let c = words[words.startIndex + 1].first, c.isASCII, c.isLetter {
                letters.append(c)
            }
            return letters.uppercased()
        }
        return String(first)
    }
}

/// L5／M4：時間顯示。預設 24 小時制（跟官方 App 一樣 13:45），設定裡可改回跟隨系統
enum TimeFormat {
    static let key = "time.24h"

    private static let fmt24: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()

    static func short(_ date: Foundation.Date) -> String {
        if UserDefaults.standard.object(forKey: key) as? Bool ?? true {
            return fmt24.string(from: date)
        }
        return date.formatted(.dateTime.hour().minute())
    }
}

/// M1：訊息排版。扁平（官方桌面版的樣子，預設）或泡泡（原本的樣子）
enum MessageLayoutStyle: String, CaseIterable, Identifiable {
    case flat, bubble
    static let key = "chat.layout"
    var id: String { rawValue }
    var label: String { self == .flat ? L("扁平") : L("泡泡") }
}

/// L3／T2：主題色（選取的聊天、自己的泡泡、連結、按鈕）。預設 Telegram 綠
enum AccentTheme: String, CaseIterable, Identifiable {
    case green, blue, purple, orange, system
    static let key = "app.accent"
    var id: String { rawValue }

    var label: String {
        switch self {
        case .green: return L("綠")
        case .blue: return L("藍")
        case .purple: return L("紫")
        case .orange: return L("橘")
        case .system: return L("跟隨系統")
        }
    }

    var color: Color {
        switch self {
        case .green: return Color(red: 0x4E / 255, green: 0xA4 / 255, blue: 0x46 / 255)
        case .blue: return Color(red: 0x2F / 255, green: 0x8C / 255, blue: 0xE0 / 255)
        case .purple: return Color(red: 0x8E / 255, green: 0x5B / 255, blue: 0xD6 / 255)
        case .orange: return Color(red: 0xE0 / 255, green: 0x7B / 255, blue: 0x2A / 255)
        case .system: return Color.accentColor
        }
    }

    static var current: AccentTheme {
        AccentTheme(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .green
    }
}

/// T2：淺色模式用純白底（官方 App 的樣子）；深色模式用系統的文字背景色
extension Color {
    static var chatSurface: Color { Color(nsColor: .textBackgroundColor) }

    /// 左側欄（資料夾欄＋聊天列表）的底色：跟白色對話區做出區隔
    static let sidebarSurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.12, alpha: 1)
            : NSColor(red: 0.945, green: 0.945, blue: 0.955, alpha: 1)
    })
}
