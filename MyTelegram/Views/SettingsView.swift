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

private struct GeneralSettingsView: View {
    @EnvironmentObject private var language: LanguageManager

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
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}
