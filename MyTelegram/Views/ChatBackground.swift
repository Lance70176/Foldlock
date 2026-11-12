import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// C2 聊天背景：預設（無）、內建漸層（淺色／深色各一組）、純色、自訂圖片；可疊一層淡淡的塗鴉圖案。
enum ChatBackgroundStyle: String, CaseIterable, Identifiable {
    case none, sky, mint, dusk, sand, night, color, image

    var id: String { rawValue }

    static let key = "chat.bg"
    static let patternKey = "chat.bg.pattern"
    static let colorKey = "chat.bg.color"
    static let imageKey = "chat.bg.image"
    static let dimKey = "chat.bg.dim"

    var label: String {
        switch self {
        case .none: return L("無")
        case .sky: return L("天空")
        case .mint: return L("薄荷")
        case .dusk: return L("暮光")
        case .sand: return L("暖沙")
        case .night: return L("夜空")
        case .color: return L("純色")
        case .image: return L("自訂圖片")
        }
    }

    /// 漸層色（左上 → 右下）；深色模式用較暗的一組
    func gradient(dark: Bool) -> [Color] {
        func c(_ hex: UInt32) -> Color {
            Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
        }
        switch (self, dark) {
        case (.sky, false): return [c(0xBFE3F7), c(0x9CC9EC), c(0xC4DDB8)]
        case (.sky, true): return [c(0x16324A), c(0x1D3B5C), c(0x1E3A33)]
        case (.mint, false): return [c(0xD3F0DA), c(0xA9DCC4), c(0xCFE7B0)]
        case (.mint, true): return [c(0x15342B), c(0x1B3F38), c(0x2A3A1E)]
        case (.dusk, false): return [c(0xE8D2F2), c(0xC9B7EE), c(0xF4C8D6)]
        case (.dusk, true): return [c(0x2E2141), c(0x2A2550), c(0x41223A)]
        case (.sand, false): return [c(0xF6E7C8), c(0xEBCFA5), c(0xF2DCC0)]
        case (.sand, true): return [c(0x3A2E1C), c(0x40301F), c(0x352A22)]
        case (.night, _): return [c(0x0F1B2E), c(0x18284A), c(0x10233A)]
        default: return []
        }
    }

    // MARK: 自訂圖片：複製一份到 App 自己的資料夾（沙盒內），只存檔名

    static var imageFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MyTelegram/Backgrounds", isDirectory: true)
    }

    static func imageURL(_ name: String) -> URL? {
        name.isEmpty ? nil : imageFolder.appendingPathComponent(name)
    }

    /// 選圖片 → 複製進資料夾、刪掉舊的；成功回傳新檔名
    @MainActor
    static func pickImage() -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.message = L("選擇聊天背景圖片")
        guard panel.runModal() == .OK, let src = panel.url else { return nil }
        let fm = FileManager.default
        try? fm.createDirectory(at: imageFolder, withIntermediateDirectories: true)
        let name = UUID().uuidString + "." + (src.pathExtension.isEmpty ? "img" : src.pathExtension.lowercased())
        do {
            try fm.copyItem(at: src, to: imageFolder.appendingPathComponent(name))
        } catch { return nil }
        // 只保留最新一張
        for old in (try? fm.contentsOfDirectory(atPath: imageFolder.path)) ?? [] where old != name {
            try? fm.removeItem(at: imageFolder.appendingPathComponent(old))
        }
        return name
    }

    /// 登出（含自動登出密碼）時刪掉自訂背景圖，不留私人照片
    static func removeCustomImage() {
        try? FileManager.default.removeItem(at: imageFolder)
        UserDefaults.standard.removeObject(forKey: imageKey)
        if UserDefaults.standard.string(forKey: key) == ChatBackgroundStyle.image.rawValue {
            UserDefaults.standard.set(ChatBackgroundStyle.none.rawValue, forKey: key)
        }
    }
}

extension Color {
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: Double(v >> 16 & 0xFF) / 255, green: Double(v >> 8 & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    var hexString: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }
}

/// 聊天室有沒有設背景（泡泡、日期分隔線據此調整對比）
private struct ChatHasBackgroundKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var chatHasBackground: Bool {
        get { self[ChatHasBackgroundKey.self] }
        set { self[ChatHasBackgroundKey.self] = newValue }
    }
}

/// 鋪在訊息列表後面的背景
struct ChatBackgroundView: View {
    @AppStorage(ChatBackgroundStyle.key) private var style = ChatBackgroundStyle.none
    @AppStorage(ChatBackgroundStyle.patternKey) private var pattern = true
    @AppStorage(ChatBackgroundStyle.colorKey) private var colorHex = "#8FB3D9"
    @AppStorage(ChatBackgroundStyle.imageKey) private var imageName = ""
    @AppStorage(ChatBackgroundStyle.dimKey) private var dim = 0.0
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { scheme == .dark }

    var body: some View {
        ZStack {
            switch style {
            case .none:
                Color.clear
            case .color:
                (Color(hex: colorHex) ?? .gray)
            case .image:
                if let url = ChatBackgroundStyle.imageURL(imageName), let img = ImageCache.image(atPath: url.path) {
                    Image(nsImage: img).resizable().scaledToFill()
                } else {
                    Color.secondary.opacity(0.1)
                }
            default:
                LinearGradient(colors: style.gradient(dark: dark), startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            if style != .none && style != .image && pattern {
                DoodlePattern(color: dark || style == .night ? .white : .black,
                              opacity: dark || style == .night ? 0.07 : 0.09)
            }
            // 圖片可以調暗；深色模式下自動多暗一點
            if style == .image {
                Color.black.opacity(min(dim + (dark ? 0.2 : 0), 0.8))
            }
        }
        .clipped()
        .allowsHitTesting(false)
    }
}

/// 塗鴉圖案：用系統圖示在 200×200 的方塊裡固定位置排列，再平鋪滿整個畫面
struct DoodlePattern: View {
    let color: Color
    let opacity: Double

    private static let symbols = [
        "paperplane", "bubble.left", "heart", "star", "moon", "camera", "music.note", "cloud",
        "leaf", "gift", "bell", "sun.max", "envelope", "lock", "face.smiling", "sparkles",
    ]
    /// (x, y, 大小, 旋轉角度)：手動排過，避免重疊
    private static let spots: [(CGFloat, CGFloat, CGFloat, Double)] = [
        (18, 22, 22, -15), (78, 12, 18, 10), (140, 30, 24, 20), (185, 80, 16, -8),
        (40, 78, 18, 25), (100, 64, 22, -20), (160, 120, 20, 12), (20, 140, 20, -5),
        (78, 128, 16, 30), (120, 170, 22, -12), (50, 186, 16, 8), (180, 176, 18, -25),
        (130, 100, 14, 0), (8, 96, 14, 15), (150, 55, 15, 18), (192, 18, 14, -30),
    ]

    var body: some View {
        Canvas { ctx, size in
            let tile: CGFloat = 200
            for i in Self.symbols.indices {
                guard let sym = ctx.resolveSymbol(id: i) else { continue }
                let s = Self.spots[i]
                var y: CGFloat = -tile
                while y < size.height + tile {
                    var x: CGFloat = -tile
                    while x < size.width + tile {
                        var c = ctx
                        c.translateBy(x: x + s.0, y: y + s.1)
                        c.rotate(by: .degrees(s.3))
                        c.draw(sym, at: .zero)
                        x += tile
                    }
                    y += tile
                }
            }
        } symbols: {
            ForEach(Array(Self.symbols.enumerated()), id: \.offset) { i, name in
                Image(systemName: name)
                    .font(.system(size: Self.spots[i].2))
                    .foregroundStyle(color.opacity(opacity))
                    .tag(i)
            }
        }
    }
}

/// 設定頁的背景縮圖選擇器
struct ChatBackgroundPicker: View {
    @AppStorage(ChatBackgroundStyle.key) private var style = ChatBackgroundStyle.none
    @AppStorage(ChatBackgroundStyle.patternKey) private var pattern = true
    @AppStorage(ChatBackgroundStyle.colorKey) private var colorHex = "#8FB3D9"
    @AppStorage(ChatBackgroundStyle.imageKey) private var imageName = ""
    @AppStorage(ChatBackgroundStyle.dimKey) private var dim = 0.0
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(96), spacing: 10), count: 4), spacing: 10) {
                ForEach(ChatBackgroundStyle.allCases) { s in
                    Button { choose(s) } label: {
                        VStack(spacing: 4) {
                            swatch(s)
                                .frame(width: 96, height: 60)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .strokeBorder(style == s ? AccentTheme.current.color : Color.secondary.opacity(0.3),
                                                      lineWidth: style == s ? 2.5 : 1)
                                )
                            Text(s.label).font(.caption)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            if style == .color {
                ColorPicker(L("背景顏色"), selection: Binding(
                    get: { Color(hex: colorHex) ?? .gray },
                    set: { colorHex = $0.hexString }
                ), supportsOpacity: false)
            }
            if style == .image {
                HStack {
                    Button(L("更換圖片…")) { if let n = ChatBackgroundStyle.pickImage() { imageName = n } }
                    Spacer()
                }
                HStack {
                    Text(L("調暗"))
                    Slider(value: $dim, in: 0...0.6)
                }
            }
            if style != .none && style != .image {
                Toggle(L("顯示圖案"), isOn: $pattern)
            }
        }
    }

    private func choose(_ s: ChatBackgroundStyle) {
        if s == .image {
            // 還沒有圖片 → 先選一張，取消就維持原樣
            if ChatBackgroundStyle.imageURL(imageName).map({ FileManager.default.fileExists(atPath: $0.path) }) != true {
                guard let n = ChatBackgroundStyle.pickImage() else { return }
                imageName = n
            }
        }
        style = s
    }

    @ViewBuilder
    private func swatch(_ s: ChatBackgroundStyle) -> some View {
        switch s {
        case .none:
            ZStack {
                Color(nsColor: .windowBackgroundColor)
                Image(systemName: "nosign").foregroundStyle(.secondary)
            }
        case .color:
            ZStack {
                Color(hex: colorHex) ?? .gray
                Image(systemName: "paintpalette").foregroundStyle(.white.opacity(0.9))
            }
        case .image:
            ZStack {
                if let url = ChatBackgroundStyle.imageURL(imageName), let img = ImageCache.image(atPath: url.path) {
                    Image(nsImage: img).resizable().scaledToFill()
                } else {
                    Color.secondary.opacity(0.15)
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
        default:
            ZStack {
                LinearGradient(colors: s.gradient(dark: scheme == .dark), startPoint: .topLeading, endPoint: .bottomTrailing)
                DoodlePattern(color: s == .night || scheme == .dark ? .white : .black, opacity: 0.1)
                    .scaleEffect(0.6)
            }
        }
    }
}
