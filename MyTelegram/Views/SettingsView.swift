import SwiftUI

/// 偏好設定（⌘,）：一般（語言）＋ App 鎖
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label(L("一般"), systemImage: "gearshape") }
            LockSettingsView()
                .tabItem { Label(L("App 鎖"), systemImage: "lock") }
        }
        .frame(width: 520)
    }
}

/// 訊息文字大小（pt）：設定頁滑桿、⌘＋ ⌘－ ⌘0 共用
enum ChatFontSize {
    static let key = "chat.fontSize"
    static let `default`: Double = 14
    static let range: ClosedRange<Double> = 11...24

    static func clamp(_ v: Double) -> Double { min(max(v, range.lowerBound), range.upperBound) }
}

private struct GeneralSettingsView: View {
    @EnvironmentObject private var language: LanguageManager
    @AppStorage(ChatFontSize.key) private var fontSize = ChatFontSize.default

    var body: some View {
        Form {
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
        .fixedSize(horizontal: false, vertical: true)
    }
}
