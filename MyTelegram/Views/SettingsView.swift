import AppKit
import SwiftUI

/// 偏好設定（⌘,）：一般（語言）＋ App 鎖
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label(L("一般"), systemImage: "gearshape") }
            if AppLockManager.featureEnabled {
                LockSettingsView()
                    .tabItem { Label(L("App 鎖"), systemImage: "lock") }
            }
        }
        .frame(width: 520)
    }
}

/// 訊息文字大小（pt）：設定頁滑桿、⌘＋ ⌘－ ⌘0 共用
enum ChatFontSize {
    static let key = "chat.fontSize"
    static let `default`: Double = 15
    static let range: ClosedRange<Double> = 11...24

    static func clamp(_ v: Double) -> Double { min(max(v, range.lowerBound), range.upperBound) }
}

/// 介面大小（倍率）：聊天列表、資料夾欄、側欄寬度、發送者名稱與時間等一起縮放。
/// 訊息內文另由「訊息文字大小」控制。
enum UIScale {
    static let key = "ui.scale"
    static let `default`: Double = 1.0
    static let range: ClosedRange<Double> = 0.85...1.4
}

/// C4 聊天列表密度：頭像大小、預覽行數、上下間距（再乘上介面大小）
enum ListDensity: String, CaseIterable, Identifiable {
    case compact, standard, comfortable
    static let key = "list.density"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .compact: return L("緊湊")
        case .standard: return L("標準")
        case .comfortable: return L("寬鬆")
        }
    }

    var avatar: CGFloat {
        switch self { case .compact: return 32; case .standard: return 44; case .comfortable: return 54 }
    }

    var previewLines: Int { self == .comfortable ? 2 : 1 }

    var padding: CGFloat {
        switch self { case .compact: return 1; case .standard: return 4; case .comfortable: return 8 }
    }

    var lineSpacing: CGFloat {
        switch self { case .compact: return 0; case .standard: return 2; case .comfortable: return 3 }
    }
}

/// C1 外觀：跟隨系統／淺色／深色（整個 App 一起切換，含設定與聊天視窗）
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    static let key = "app.appearance"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return L("跟隨系統")
        case .light: return L("淺色")
        case .dark: return L("深色")
        }
    }

    static var current: AppearanceMode {
        AppearanceMode(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system
    }

    func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

private struct GeneralSettingsView: View {
    @EnvironmentObject private var language: LanguageManager
    @AppStorage(ChatFontSize.key) private var fontSize = ChatFontSize.default
    @AppStorage(AppearanceMode.key) private var appearance = AppearanceMode.system
    @AppStorage(UIScale.key) private var uiScale = UIScale.default
    @AppStorage(MessageLayoutStyle.key) private var layoutStyle = MessageLayoutStyle.flat
    @AppStorage(TimeFormat.key) private var use24h = true
    @AppStorage(AccentTheme.key) private var accent = AccentTheme.green
    @AppStorage(ListDensity.key) private var density = ListDensity.standard
    @AppStorage(Autoplay.gifKey) private var autoGif = true
    @AppStorage(Autoplay.videoKey) private var autoVideo = true
    @AppStorage(Autoplay.stickerKey) private var autoSticker = true
    @AppStorage(DownloadFolder.askKey) private var askDownloadPath = true
    @State private var downloadPath = DownloadFolder.displayPath
    @State private var hasCustomDownloadFolder = DownloadFolder.custom != nil

    var body: some View {
        Form {
            Section {
                HStack {
                    Image(systemName: "textformat.size.smaller")
                    Slider(value: $uiScale, in: UIScale.range, step: 0.05)
                    Image(systemName: "textformat.size.larger")
                    Text("\(Int((uiScale * 100).rounded()))%").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                Button(L("恢復預設大小")) { uiScale = UIScale.default }
                    .disabled(uiScale == UIScale.default)
            } header: {
                Text(L("介面大小"))
            } footer: {
                Text(L("放大聊天列表、資料夾欄、名稱與時間等介面元素；訊息內文請用下方的「訊息文字大小」。"))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Picker(L("聊天列表密度"), selection: $density) {
                    ForEach(ListDensity.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text(L("聊天列表密度"))
            } footer: {
                Text(L("緊湊：小頭像、列距較小；寬鬆：大頭像、預覽顯示兩行。"))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Picker(L("訊息排版"), selection: $layoutStyle) {
                    ForEach(MessageLayoutStyle.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker(L("主題色"), selection: $accent) {
                    ForEach(AccentTheme.allCases) { a in
                        Label { Text(a.label) } icon: {
                            Image(systemName: "circle.fill").foregroundStyle(a.color)
                        }
                        .tag(a)
                    }
                }
                Toggle(L("24 小時制時間"), isOn: $use24h)
            } header: {
                Text(L("聊天外觀"))
            } footer: {
                Text(L("扁平：跟官方桌面版一樣，頭像與名字在每串訊息開頭、時間在右側；泡泡：左右對話泡泡。"))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Picker(L("外觀"), selection: $appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: appearance) { _, new in new.apply() }
            } header: {
                Text(L("外觀"))
            }

            Section {
                Toggle(L("自動播放 GIF"), isOn: $autoGif)
                Toggle(L("自動播放影片"), isOn: $autoVideo)
                Toggle(L("播放動態貼圖"), isOn: $autoSticker)
            } header: {
                Text(L("自動播放"))
            } footer: {
                Text(L("在聊天中靜音循環播放；影片只自動播放 15 MB 以內的。點一下用播放器開啟（有聲音）。"))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                LabeledContent(L("下載資料夾")) {
                    HStack {
                        Text(downloadPath).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(.secondary).help(downloadPath)
                        Button(L("選擇…")) {
                            if DownloadFolder.choose() { refreshDownloadFolder() }
                        }
                    }
                }
                Toggle(L("每次都詢問儲存位置"), isOn: $askDownloadPath)
                Button(L("改回「下載項目」")) {
                    DownloadFolder.reset()
                    refreshDownloadFolder()
                }
                .disabled(!hasCustomDownloadFolder)
            } header: {
                Text(L("下載"))
            } footer: {
                Text(L("「另存為…」與「儲存圖片…」會從這個資料夾開始；關閉「每次都詢問」後直接存進去，不再跳出視窗。"))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                ChatBackgroundPicker()
            } header: {
                Text(L("聊天背景"))
            }

            Section {
                Picker(L("介面語言"), selection: $language.choice) {
                    ForEach(AppLanguage.allCases) { Text($0.menuName).tag($0) }
                }
            } header: {
                Text(L("語言"))
            } footer: {
                Text(L("切換後立即生效。")).font(.caption).foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Text("A").font(.system(size: 11))
                    Slider(value: $fontSize, in: ChatFontSize.range, step: 1)
                    Text("A").font(.system(size: 20))
                    Text("\(Int(fontSize)) pt").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                // 預覽：用跟聊天泡泡一樣的樣式
                HStack {
                    Spacer()
                    Text(L("這是訊息文字的大小預覽。"))
                        .font(.system(size: fontSize))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 14).fill(.tint))
                }
                Button(L("恢復預設大小")) { fontSize = ChatFontSize.default }
                    .disabled(fontSize == ChatFontSize.default)
            } header: {
                Text(L("訊息文字大小"))
            } footer: {
                Text(L("也可以用 ⌘＋ / ⌘－ 調整，⌘0 恢復預設。")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(height: 560) // 固定高度：內容較長時可捲動，避免超出螢幕被裁掉
    }

    private func refreshDownloadFolder() {
        downloadPath = DownloadFolder.displayPath
        hasCustomDownloadFolder = DownloadFolder.custom != nil
    }
}
